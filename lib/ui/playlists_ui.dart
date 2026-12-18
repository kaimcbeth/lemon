import 'package:flutter/material.dart';

import '../library.dart';
import '../playlists.dart';
import 'track_drag.dart';
import 'widgets.dart';

/// The PLAYLISTS part of the sidebar.
class PlaylistSidebar extends StatelessWidget {
  const PlaylistSidebar({
    super.key,
    required this.library,
    required this.selectedId,
    required this.onSelect,
  });

  final LibraryStore library;
  final int? selectedId;
  final ValueChanged<Playlist> onSelect;

  Future<void> _newPlaylist(BuildContext context, {required bool smart}) async {
    if (smart) {
      final r = await showSmartPlaylistDialog(context, name: 'Smart Playlist', rules: null);
      if (r != null) onSelect(library.createPlaylist(r.$1, smart: r.$2));
    } else {
      final name = await askName(context, 'New Playlist', 'Untitled Playlist');
      if (name != null) onSelect(library.createPlaylist(name));
    }
  }

  Future<void> _menu(BuildContext context, Playlist pl, Offset pos) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
      items: [
        const PopupMenuItem(value: 'rename', child: Text('Rename…')),
        if (pl.isSmart) const PopupMenuItem(value: 'edit', child: Text('Edit Rules…')),
        const PopupMenuItem(value: 'delete', child: Text('Delete Playlist')),
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case 'rename':
        final name = await askName(context, 'Rename Playlist', pl.name);
        if (name != null) library.renamePlaylist(pl, name);
      case 'edit':
        final r = await showSmartPlaylistDialog(context, name: pl.name, rules: pl.smart);
        if (r != null) {
          if (r.$1 != pl.name) library.renamePlaylist(pl, r.$1);
          library.updateRules(pl, r.$2);
        }
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Delete “${pl.name}”?'),
            content: const Text('The songs stay in your library.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
            ],
          ),
        );
        if (ok == true) library.deletePlaylist(pl);
    }
  }

  /// Songs dropped on a normal playlist are added to its end. Smart playlists
  /// pick their own songs, so they don't take drops.
  Widget _dropTarget(BuildContext context, Playlist pl, Widget child) {
    if (pl.isSmart) return child;
    return DragTarget<TrackDrag>(
      onWillAcceptWithDetails: (d) => d.data.tracks.isNotEmpty,
      onAcceptWithDetails: (d) {
        final dropped = d.data.tracks;
        final added = library.addToPlaylist(pl, dropped);
        _tell(context, playlistDropMessage(pl.name, dropped.length, added));
      },
      builder: (context, candidates, _) => _dropHighlight(candidates.isNotEmpty, child),
    );
  }

  /// Songs dropped on the PLAYLISTS heading (or the empty space under it) make a new playlist.
  Widget _newPlaylistDropTarget(BuildContext context, Widget child, {bool fill = false}) {
    return DragTarget<TrackDrag>(
      onWillAcceptWithDetails: (d) => d.data.tracks.isNotEmpty,
      onAcceptWithDetails: (d) async {
        final tracks = d.data.tracks;
        final name = await askName(context, 'New Playlist', 'Untitled Playlist');
        if (name == null || !context.mounted) return;
        onSelect(library.createPlaylist(name, tracks: tracks));
      },
      builder: (context, candidates, _) {
        final over = candidates.isNotEmpty;
        final box = _dropHighlight(over, child);
        if (!over) return fill ? SizedBox.expand(child: Align(alignment: Alignment.topLeft, child: box)) : box;
        final hint = Stack(clipBehavior: Clip.none, children: [
          box,
          const Positioned(
            right: 30,
            top: 0,
            bottom: 0,
            child: Center(
              child:
                  Text('New playlist', style: TextStyle(fontSize: 11, color: kLemonColor, fontWeight: FontWeight.w600)),
            ),
          ),
        ]);
        return fill ? SizedBox.expand(child: Align(alignment: Alignment.topLeft, child: hint)) : hint;
      },
    );
  }

  /// A lemon tint and outline on whatever the songs are held over. The outline is
  /// drawn on top, so nothing shifts when it appears.
  static Widget _dropHighlight(bool over, Widget child) => AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        decoration: BoxDecoration(
          color: over ? kLemonColor.withValues(alpha: 0.22) : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        foregroundDecoration: over
            ? BoxDecoration(border: Border.all(color: kLemonColor, width: 1.5), borderRadius: BorderRadius.circular(7))
            : null,
        child: child,
      );

  static void _tell(BuildContext context, String text) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
  }

  @override
  Widget build(BuildContext context) {
    const header = TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white38, letterSpacing: 1);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _newPlaylistDropTarget(
          context,
          Row(children: [
            const Expanded(child: Text('PLAYLISTS', style: header)),
            PopupMenuButton<String>(
              tooltip: 'New playlist',
              padding: EdgeInsets.zero,
              iconSize: 16,
              icon: const Icon(Icons.add, size: 16, color: Colors.white54),
              onSelected: (v) => _newPlaylist(context, smart: v == 'smart'),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'plain', child: Text('New Playlist')),
                PopupMenuItem(value: 'smart', child: Text('New Smart Playlist…')),
              ],
            ),
          ])),
      Expanded(
        child: library.playlists.isEmpty
            ? _newPlaylistDropTarget(
                context,
                const Padding(
                  padding: EdgeInsets.only(top: 4),
                  child: Text('Click + to make one, or drag songs here',
                      style: TextStyle(fontSize: 12, color: Colors.white30)),
                ),
                fill: true)
            : ListView(
                children: [
                  for (final pl in library.playlists)
                    _dropTarget(
                        context,
                        pl,
                        GestureDetector(
                          onTap: () => onSelect(pl),
                          onSecondaryTapDown: (d) => _menu(context, pl, d.globalPosition),
                          onLongPressStart: (d) => _menu(context, pl, d.globalPosition),
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 2),
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                            decoration: BoxDecoration(
                              color: pl.id == selectedId ? kLemonColor.withValues(alpha: 0.18) : null,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(children: [
                              Icon(pl.isSmart ? Icons.auto_awesome : Icons.queue_music,
                                  size: 15, color: pl.id == selectedId ? kLemonColor : Colors.white54),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(pl.name,
                                    style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis),
                              ),
                            ]),
                          ),
                        )),
                ],
              ),
      ),
    ]);
  }
}

Future<String?> askName(BuildContext context, String title, String initial) {
  final c = TextEditingController(text: initial);
  c.selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: c,
        autofocus: true,
        onSubmitted: (v) => Navigator.pop(ctx, v.trim().isEmpty ? null : v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, c.text.trim().isEmpty ? null : c.text.trim()),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

/// Edits a smart playlist. Returns (name, rules) or null if cancelled.
Future<(String, SmartRules)?> showSmartPlaylistDialog(BuildContext context,
    {required String name, required SmartRules? rules}) {
  final copy = SmartRules.decode(rules?.encode());
  if (copy.rules.isEmpty) copy.rules.add(Rule(RuleField.rating, '>=', '8'));
  return showDialog<(String, SmartRules)>(
    context: context,
    builder: (ctx) => _SmartDialog(name: name, rules: copy),
  );
}

class _SmartDialog extends StatefulWidget {
  const _SmartDialog({required this.name, required this.rules});
  final String name;
  final SmartRules rules;

  @override
  State<_SmartDialog> createState() => _SmartDialogState();
}

class _SmartDialogState extends State<_SmartDialog> {
  late final _name = TextEditingController(text: widget.name);
  late final _limit = TextEditingController(text: widget.rules.limit?.toString() ?? '');
  final Map<Rule, TextEditingController> _values = {};

  SmartRules get r => widget.rules;

  TextEditingController _valueFor(Rule rule) => _values.putIfAbsent(
      rule, () => TextEditingController(text: rule.value)..addListener(() => rule.value = _values[rule]!.text));

  @override
  void dispose() {
    _name.dispose();
    _limit.dispose();
    for (final c in _values.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Smart Playlist'),
      content: SizedBox(
        width: 620,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name', isDense: true)),
          const SizedBox(height: 14),
          Row(children: [
            const Text('Include songs that match '),
            DropdownButton<bool>(
              value: r.matchAll,
              isDense: true,
              items: const [
                DropdownMenuItem(value: true, child: Text('all')),
                DropdownMenuItem(value: false, child: Text('any')),
              ],
              onChanged: (v) => setState(() => r.matchAll = v ?? true),
            ),
            const Text(' of these rules:'),
          ]),
          const SizedBox(height: 8),
          for (final rule in r.rules)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(
                  width: 140,
                  child: DropdownButton<RuleField>(
                    value: rule.field,
                    isExpanded: true,
                    isDense: true,
                    items: [for (final f in RuleField.values) DropdownMenuItem(value: f, child: Text(f.label))],
                    onChanged: (f) => setState(() {
                      if (f == null) return;
                      final kindChanged = f.kind != rule.field.kind;
                      rule.field = f;
                      if (kindChanged) rule.op = kRuleOps[f.kind]!.first.$1;
                    }),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 200,
                  child: DropdownButton<String>(
                    value: rule.op,
                    isExpanded: true,
                    isDense: true,
                    items: [
                      for (final (op, label) in kRuleOps[rule.field.kind]!)
                        DropdownMenuItem(value: op, child: Text(label)),
                    ],
                    onChanged: (op) => setState(() => rule.op = op ?? rule.op),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: rule.op == 'empty' || rule.op == 'never'
                      ? const SizedBox()
                      : TextField(
                          controller: _valueFor(rule),
                          decoration: const InputDecoration(isDense: true),
                        ),
                ),
                IconButton(
                  icon: const Icon(Icons.remove_circle_outline, size: 18),
                  onPressed: r.rules.length <= 1 ? null : () => setState(() => r.rules.remove(rule)),
                ),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => r.rules.add(Rule(RuleField.artist, 'contains', ''))),
              icon: const Icon(Icons.add),
              label: const Text('Add rule'),
            ),
          ),
          Row(children: [
            const Text('Limit to '),
            SizedBox(
              width: 70,
              child: TextField(
                controller: _limit,
                decoration: const InputDecoration(isDense: true, hintText: 'all'),
                keyboardType: TextInputType.number,
              ),
            ),
            const Text(' songs'),
          ]),
          const SizedBox(height: 8),
          const Text('Example: Rating is at least 8, and Date added is in the last 30 days.',
              style: TextStyle(fontSize: 12, color: Colors.white38)),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            r.limit = int.tryParse(_limit.text.trim());
            Navigator.pop(context, (_name.text.trim().isEmpty ? 'Smart Playlist' : _name.text.trim(), r));
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
