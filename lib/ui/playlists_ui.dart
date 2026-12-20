import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../library.dart';
import '../playlists.dart';
import 'art_drop.dart';
import 'track_drag.dart';
import 'widgets.dart';

enum _Zone { before, inside, after }

/// What is carried while a playlist is dragged in the sidebar (onto another one, to put it inside).
class PlaylistDrag {
  const PlaylistDrag(this.playlist);
  final Playlist playlist;
}

/// The PLAYLISTS part of the sidebar: playlists, with their sub-playlists folded underneath.
class PlaylistSidebar extends StatefulWidget {
  const PlaylistSidebar({
    super.key,
    required this.library,
    required this.selectedId,
    required this.onSelect,
  });

  final LibraryStore library;
  final int? selectedId;
  final ValueChanged<Playlist> onSelect;

  @override
  State<PlaylistSidebar> createState() => _PlaylistSidebarState();
}

class _PlaylistSidebarState extends State<PlaylistSidebar> {
  /// Playlists whose sub-playlists are showing.
  final Set<int> _open = {};
  int? _openedFor;

  LibraryStore get library => widget.library;

  @override
  void didUpdateWidget(PlaylistSidebar old) {
    super.didUpdateWidget(old);
    _revealSelected();
  }

  @override
  void initState() {
    super.initState();
    _revealSelected();
  }

  /// Unfolds the playlists the selected one sits inside, so it can be seen.
  void _revealSelected() {
    final id = widget.selectedId;
    if (id == null || id == _openedFor) return;
    _openedFor = id;
    final pl = library.playlists.where((p) => p.id == id).firstOrNull;
    if (pl == null) return;
    _open.addAll(playlistAncestors(pl, library.playlists).map((p) => p.id));
  }

  Future<void> _newPlaylist(BuildContext context, {required bool smart, Playlist? parent}) async {
    if (smart) {
      final r = await showSmartPlaylistDialog(context, name: 'Smart Playlist', rules: null);
      if (r != null) widget.onSelect(library.createPlaylist(r.$1, smart: r.$2, parent: parent));
    } else {
      final name = await askName(context, parent == null ? 'New Playlist' : 'New Sub-playlist in “${parent.name}”',
          parent == null ? 'Untitled Playlist' : 'Untitled');
      if (name != null) {
        if (parent != null) setState(() => _open.add(parent.id));
        widget.onSelect(library.createPlaylist(name, parent: parent));
      }
    }
  }

  Future<void> _menu(BuildContext context, Playlist pl, Offset pos) async {
    final all = library.playlists;
    final siblings = childPlaylists(pl.parentId, all);
    final i = siblings.indexWhere((s) => s.id == pl.id);
    final choice = await showPlaylistMenu(context, pl, pos, all: all, first: i == 0, last: i == siblings.length - 1);
    if (!context.mounted || choice == null) return;
    if (choice == 'sub') setState(() => _open.add(pl.id));
    await runPlaylistAction(context, library, pl, choice, onSelect: widget.onSelect, position: pos);
  }

  /// Where a dragged playlist would land on a sub-playlist's row: just above it, inside it, or just below it.
  /// Rows at the top level only take playlists inside them, since the top level is in name order.
  ({int id, _Zone zone})? _over;

  _Zone _zoneAt(BuildContext rowContext, Playlist target, Offset global) {
    if (target.parentId == null) return _Zone.inside;
    final box = rowContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return _Zone.inside;
    final y = box.globalToLocal(global).dy / box.size.height;
    // A sub-playlist that holds others gets a bigger middle, so it's easy to drop into.
    final edge = library.playlists.any((c) => c.parentId == target.id) ? 0.28 : 0.4;
    if (y < edge) return _Zone.before;
    if (y > 1 - edge) return _Zone.after;
    return _Zone.inside;
  }

  bool _canDrop(Playlist dragged, Playlist target, _Zone zone) {
    final all = library.playlists;
    if (dragged.id == target.id) return false;
    if (zone == _Zone.inside) return dragged.parentId != target.id && canNest(dragged, target, all);
    final parent = all.where((p) => p.id == target.parentId).firstOrNull;
    return parent != null && canNest(dragged, parent, all);
  }

  /// A normal playlist takes dropped songs (added to its end). A playlist dragged onto a sub-playlist's top or
  /// bottom edge moves just above or below it; dropped on the middle of any playlist, it goes inside.
  Widget _dropTarget(BuildContext context, Playlist pl, Widget child) {
    return Builder(builder: (rowContext) {
      return DragTarget<Object>(
        onWillAcceptWithDetails: (d) => switch (d.data) {
          TrackDrag t => !pl.isSmart && t.tracks.isNotEmpty,
          PlaylistDrag p => p.playlist.id != pl.id,
          _ => false,
        },
        onMove: (d) {
          if (d.data is! PlaylistDrag) return;
          final zone = _zoneAt(rowContext, pl, d.offset);
          if (_over?.id != pl.id || _over?.zone != zone) setState(() => _over = (id: pl.id, zone: zone));
        },
        onLeave: (_) {
          if (_over?.id == pl.id) setState(() => _over = null);
        },
        onAcceptWithDetails: (d) {
          switch (d.data) {
            case TrackDrag t:
              final dropped = t.tracks;
              final added = library.addToPlaylist(pl, dropped);
              _tell(context, playlistDropMessage(pl.name, dropped.length, added));
            case PlaylistDrag p:
              final zone = _zoneAt(rowContext, pl, d.offset);
              setState(() => _over = null);
              if (!_canDrop(p.playlist, pl, zone)) return;
              if (zone == _Zone.inside) {
                if (library.movePlaylist(p.playlist, pl)) {
                  setState(() => _open.add(pl.id));
                  _tell(context, '“${p.playlist.name}” is now inside “${pl.name}”');
                }
              } else {
                library.placePlaylist(p.playlist, pl, after: zone == _Zone.after);
              }
          }
        },
        builder: (context, candidates, _) {
          if (candidates.isEmpty) return _dropHighlight(false, child);
          final dragged = candidates.first;
          if (dragged is! PlaylistDrag) return _dropHighlight(true, child);
          final zone = _over?.id == pl.id ? _over!.zone : _Zone.inside;
          if (!_canDrop(dragged.playlist, pl, zone)) return child;
          if (zone == _Zone.inside) return _dropHighlight(true, child);
          return _insertLine(child, after: zone == _Zone.after, indent: 2.0 + 16 + 2 + (_depthOf(pl)) * 14);
        },
      );
    });
  }

  int _depthOf(Playlist pl) => playlistAncestors(pl, library.playlists).length;

  /// A lemon line along the top or bottom of a row: where a dragged playlist will go.
  static Widget _insertLine(Widget child, {required bool after, required double indent}) => Stack(
        clipBehavior: Clip.none,
        children: [
          child,
          Positioned(
            left: indent,
            right: 4,
            top: after ? null : -2,
            bottom: after ? 0 : null,
            child: IgnorePointer(
              child: Container(
                height: 2.5,
                decoration: BoxDecoration(color: kLemonColor, borderRadius: BorderRadius.circular(2)),
              ),
            ),
          ),
        ],
      );

  /// Songs dropped on the PLAYLISTS heading (or the empty space under it) make a new playlist. A sub-playlist
  /// dropped there goes back to the top level.
  Widget _newPlaylistDropTarget(BuildContext context, Widget child, {bool fill = false}) {
    return DragTarget<Object>(
      onWillAcceptWithDetails: (d) => switch (d.data) {
        TrackDrag t => t.tracks.isNotEmpty,
        PlaylistDrag p => p.playlist.parentId != null,
        _ => false,
      },
      onAcceptWithDetails: (d) async {
        switch (d.data) {
          case PlaylistDrag p:
            library.movePlaylist(p.playlist, null);
          case TrackDrag t:
            final tracks = t.tracks;
            final name = await askName(context, 'New Playlist', 'Untitled Playlist');
            if (name == null || !context.mounted) return;
            widget.onSelect(library.createPlaylist(name, tracks: tracks));
        }
      },
      builder: (context, candidates, _) {
        final over = candidates.isNotEmpty;
        final box = _dropHighlight(over, child);
        if (!over) return fill ? SizedBox.expand(child: Align(alignment: Alignment.topLeft, child: box)) : box;
        final label = candidates.first is PlaylistDrag ? 'Top level' : 'New playlist';
        final hint = Stack(clipBehavior: Clip.none, children: [
          box,
          Positioned(
            right: 30,
            top: 0,
            bottom: 0,
            child: Center(
              child: Text(label, style: const TextStyle(fontSize: 11, color: kLemonColor, fontWeight: FontWeight.w600)),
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

  /// The playlists to show: the top level, and the sub-playlists of every unfolded one.
  List<(Playlist, int)> _rows() {
    final out = <(Playlist, int)>[];
    void walk(int? parent, int depth) {
      for (final pl in childPlaylists(parent, library.playlists)) {
        out.add((pl, depth));
        if (_open.contains(pl.id)) walk(pl.id, depth + 1);
      }
    }

    walk(null, 0);
    return out;
  }

  Widget _row(BuildContext context, Playlist pl, int depth) {
    final sel = pl.id == widget.selectedId;
    final hasChildren = library.playlists.any((c) => c.parentId == pl.id);
    final open = _open.contains(pl.id);
    final row = Container(
      margin: const EdgeInsets.only(bottom: 2),
      padding: EdgeInsets.only(left: 2.0 + depth * 14, right: 8, top: 5, bottom: 5),
      decoration: BoxDecoration(
        color: sel ? kLemonColor.withValues(alpha: 0.18) : null,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(children: [
        SizedBox(
          width: 16,
          child: hasChildren
              ? GestureDetector(
                  key: ValueKey('playlist-fold-${pl.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => setState(() => open ? _open.remove(pl.id) : _open.add(pl.id)),
                  child: Icon(open ? Icons.expand_more : Icons.chevron_right, size: 15, color: Colors.white54),
                )
              : null,
        ),
        const SizedBox(width: 2),
        Icon(
            pl.isSmart
                ? Icons.auto_awesome
                : hasChildren
                    ? Icons.auto_stories
                    : Icons.queue_music,
            size: 15,
            color: sel ? kLemonColor : Colors.white54),
        const SizedBox(width: 8),
        Expanded(child: Text(pl.name, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
      ]),
    );
    return _dropTarget(
      context,
      pl,
      SlopDraggable<PlaylistDrag>(
        data: PlaylistDrag(pl),
        dragAnchorStrategy: pointerDragAnchorStrategy,
        feedback: Transform.translate(
          offset: const Offset(12, 8),
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF2E2E31),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: kLemonColor.withValues(alpha: 0.7)),
              ),
              child: Text(pl.name, style: const TextStyle(fontSize: 12, color: Colors.white)),
            ),
          ),
        ),
        child: GestureDetector(
          onTap: () => widget.onSelect(pl),
          onSecondaryTapDown: (d) => _menu(context, pl, d.globalPosition),
          onLongPressStart: (d) => _menu(context, pl, d.globalPosition),
          child: row,
        ),
      ),
    );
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
            : ListView(children: [for (final (pl, depth) in _rows()) _row(context, pl, depth)]),
      ),
    ]);
  }
}

/// The right-click menu of a playlist (in the sidebar, or the "…" on its page). [first] and [last]: where it sits
/// among its parent's sub-playlists, for Move Up and Move Down.
Future<String?> showPlaylistMenu(BuildContext context, Playlist pl, Offset pos,
    {required List<Playlist> all, bool first = true, bool last = true}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final nested = pl.parentId != null;
  final canMoveInto = playlistOutline(all).any((e) => canNest(pl, e.$1, all) && e.$1.id != pl.parentId);
  return showMenu<String>(
    context: context,
    position: RelativeRect.fromRect(pos & const Size(1, 1), Offset.zero & overlay.size),
    items: [
      const PopupMenuItem(value: 'details', child: Text('Edit Details…')),
      if (pl.isSmart) const PopupMenuItem(value: 'edit', child: Text('Edit Rules…')),
      const PopupMenuItem(value: 'sub', child: Text('New Sub-playlist…')),
      const PopupMenuDivider(),
      if (nested && !first) const PopupMenuItem(value: 'up', child: Text('Move Up')),
      if (nested && !last) const PopupMenuItem(value: 'down', child: Text('Move Down')),
      if (canMoveInto) const PopupMenuItem(value: 'into', child: Text('Move Into…')),
      if (nested) const PopupMenuItem(value: 'top', child: Text('Move to Top Level')),
      const PopupMenuItem(value: 'delete', child: Text('Delete Playlist')),
    ],
  );
}

/// Does what [showPlaylistMenu] picked.
Future<void> runPlaylistAction(BuildContext context, LibraryStore library, Playlist pl, String choice,
    {required ValueChanged<Playlist> onSelect, required Offset position}) async {
  switch (choice) {
    case 'details':
      await showPlaylistDetailsDialog(context, library, pl);
    case 'edit':
      final r = await showSmartPlaylistDialog(context, name: pl.name, rules: pl.smart);
      if (r != null) {
        if (r.$1 != pl.name) library.renamePlaylist(pl, r.$1);
        library.updateRules(pl, r.$2);
      }
    case 'sub':
      final name = await askName(context, 'New Sub-playlist in “${pl.name}”', 'Untitled');
      if (name != null) onSelect(library.createPlaylist(name, parent: pl));
    case 'up':
      library.reorderPlaylist(pl, -1);
    case 'down':
      library.reorderPlaylist(pl, 1);
    case 'top':
      library.movePlaylist(pl, null);
    case 'into':
      final all = library.playlists;
      final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
      final target = await showMenu<int>(
        context: context,
        position: RelativeRect.fromRect(position & const Size(1, 1), Offset.zero & overlay.size),
        items: [
          for (final (p, depth) in playlistOutline(all))
            if (canNest(pl, p, all) && p.id != pl.parentId)
              PopupMenuItem(
                value: p.id,
                child: Padding(padding: EdgeInsets.only(left: depth * 14.0), child: Text(p.name)),
              ),
        ],
      );
      final to = all.where((p) => p.id == target).firstOrNull;
      if (to != null) library.movePlaylist(pl, to);
    case 'delete':
      final subs = childPlaylists(pl.id, library.playlists).length;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Delete “${pl.name}”?'),
          content: Text(subs == 0
              ? 'The songs stay in your library.'
              : 'The songs stay in your library, and its $subs sub-playlist${subs == 1 ? '' : 's'} '
                  'move${subs == 1 ? 's' : ''} up a level.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok == true) library.deletePlaylist(pl);
  }
}

/// Edits a playlist's name, dates, description and picture.
Future<void> showPlaylistDetailsDialog(BuildContext context, LibraryStore library, Playlist pl) =>
    showDialog<void>(context: context, builder: (_) => _DetailsDialog(library: library, playlist: pl));

class _DetailsDialog extends StatefulWidget {
  const _DetailsDialog({required this.library, required this.playlist});
  final LibraryStore library;
  final Playlist playlist;

  @override
  State<_DetailsDialog> createState() => _DetailsDialogState();
}

class _DetailsDialogState extends State<_DetailsDialog> {
  late final _name = TextEditingController(text: widget.playlist.name);
  late final _dates = TextEditingController(text: widget.playlist.dates);
  late final _about = TextEditingController(text: widget.playlist.description);
  // Picked but not yet saved: a file to use, or '' to remove the picture.
  String? _photo;

  @override
  void dispose() {
    _name.dispose();
    _dates.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, dialogTitle: 'Choose a picture');
    final path = r?.files.single.path;
    if (path != null) setState(() => _photo = path);
  }

  Future<void> _useArt(PickedArt art) async {
    final path = await art.toTempFile();
    if (mounted) setState(() => _photo = path);
  }

  Future<void> _save() async {
    final pl = widget.playlist;
    final name = _name.text.trim().isEmpty ? pl.name : _name.text.trim();
    widget.library.updatePlaylistDetails(pl, name: name, dates: _dates.text, description: _about.text);
    if (_photo != null) await widget.library.setPlaylistPhoto(pl, _photo!.isEmpty ? null : _photo);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final shown = _photo == null ? widget.playlist.photo : (_photo!.isEmpty ? null : _photo);
    return ArtPasteShortcut(
        onArt: _useArt,
        child: AlertDialog(
      title: const Text('Playlist Details'),
      content: SizedBox(
        width: 520,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            ArtDropZone(
              onArt: _useArt,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 150,
                  height: 150,
                  color: Colors.white10,
                  child: shown == null
                      ? const Icon(Icons.add_photo_alternate_outlined, size: 40, color: Colors.white38)
                      : Image.file(File(shown),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.white38)),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: _choose, child: Text(shown == null ? 'Choose Picture…' : 'Change Picture…')),
            if (canPasteArt)
              const Text('or drop or paste one', style: TextStyle(fontSize: 11, color: Colors.white38)),
            if (shown != null) TextButton(onPressed: () => setState(() => _photo = ''), child: const Text('Remove')),
          ]),
          const SizedBox(width: 18),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                  controller: _name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Name', isDense: true)),
              const SizedBox(height: 10),
              TextField(
                controller: _dates,
                decoration: const InputDecoration(labelText: 'When', hintText: 'Feb 2017 – Nov 2017', isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _about,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Description', isDense: true),
              ),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    ));
  }
}

/// Asks for a song's note in a playlist: why it's there. Returns the new note ('' to clear it), or null if cancelled.
Future<String?> askNote(BuildContext context, Track track, String initial) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Note for “${track.title}”'),
      content: SizedBox(
        width: 460,
        child: TextField(
          controller: c,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(hintText: 'What this song reminds you of'),
        ),
      ),
      actions: [
        if (initial.isNotEmpty) TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Remove Note')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Save')),
      ],
    ),
  );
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
