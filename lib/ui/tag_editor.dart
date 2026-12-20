import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../id3.dart';
import '../tags.dart';
import '../library.dart';
import 'art_drop.dart';
import 'genre_dialog.dart';
import 'widgets.dart';

/// Edits tags for one or many songs. Only fields you change are written.
Future<void> showTagEditor(BuildContext context, LibraryStore library, List<Track> tracks) {
  return showDialog(context: context, builder: (_) => _TagEditor(library: library, tracks: tracks));
}

class _TagEditor extends StatefulWidget {
  const _TagEditor({required this.library, required this.tracks});
  final LibraryStore library;
  final List<Track> tracks;

  @override
  State<_TagEditor> createState() => _TagEditorState();
}

class _TagEditorState extends State<_TagEditor> {
  static const _fields = [
    ('title', 'Title'),
    ('artist', 'Artist'),
    ('album', 'Album'),
    ('album_artist', 'Album artist'),
    ('genre', 'Genre'),
    ('year', 'Year'),
    ('track_no', 'Track #'),
    ('disc_no', 'Disc #'),
  ];

  final Map<String, TextEditingController> _c = {};
  final Map<String, String> _initial = {};
  final Set<String> _mixed = {};
  Uint8List? _art;
  Uint8List? _newArt;
  String _newArtMime = 'image/jpeg';
  bool _removeArt = false;
  late final List<String> _genres = libraryGenres(widget.library.tracks);
  bool _saving = false;
  String? _error;

  List<Track> get tracks => widget.tracks;
  bool get many => tracks.length > 1;

  String _value(Track t, String key) => switch (key) {
        'title' => t.title,
        'artist' => t.artist,
        'album' => t.album,
        'album_artist' => t.albumArtist,
        'genre' => t.genre,
        'year' => t.year,
        'track_no' => t.trackNo?.toString() ?? '',
        'disc_no' => t.discNo?.toString() ?? '',
        _ => '',
      };

  @override
  void initState() {
    super.initState();
    for (final (key, _) in _fields) {
      final values = tracks.map((t) => _value(t, key)).toSet();
      final v = values.length == 1 ? values.first : '';
      if (values.length > 1) _mixed.add(key);
      _initial[key] = v;
      _c[key] = TextEditingController(text: v)..addListener(() => setState(() {}));
    }
    loadArtwork(tracks.first.path).then((b) {
      if (mounted) setState(() => _art = b);
    });
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickArt() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final f = r?.files.firstOrNull;
    if (f == null) return;
    final bytes = f.bytes ?? (f.path == null ? null : await File(f.path!).readAsBytes());
    if (bytes == null) return;
    setState(() {
      _newArt = bytes;
      _newArtMime = (f.extension ?? '').toLowerCase() == 'png' ? 'image/png' : 'image/jpeg';
      _removeArt = false;
    });
  }

  void _useArt(PickedArt art) => setState(() {
        _newArt = art.bytes;
        _newArtMime = art.mime;
        _removeArt = false;
      });

  Future<void> _save() async {
    final changes = <String, String>{};
    for (final (key, _) in _fields) {
      final text = _c[key]!.text;
      // For several songs, an untouched "mixed" field is left alone.
      if (text != _initial[key]) changes[key] = text;
    }
    if (changes.isEmpty && _newArt == null && !_removeArt) {
      Navigator.pop(context);
      return;
    }
    setState(() => _saving = true);
    final paths = tracks.map((t) => t.path).toList();
    final art = _newArt, mime = _newArtMime, remove = _removeArt;
    final failed = await writeFieldsInBackground([for (final p in paths) (p, changes)],
        picture: art, pictureMime: mime, removePicture: remove);
    await widget.library.addFiles(paths);
    if (!mounted) return;
    if (failed > 0) {
      setState(() {
        _saving = false;
        _error = "Couldn't save $failed file${failed == 1 ? '' : 's'}.";
      });
    } else {
      Navigator.pop(context);
    }
  }

  InputDecoration _decoration(String key, String label) => InputDecoration(
        labelText: label,
        isDense: true,
        hintText: _mixed.contains(key) ? 'Mixed — leave empty to keep each song\'s own' : null,
        floatingLabelBehavior: _mixed.contains(key) ? FloatingLabelBehavior.always : null,
      );

  @override
  Widget build(BuildContext context) {
    final shownArt = _removeArt ? null : (_newArt ?? _art);
    return ArtPasteShortcut(
        onArt: _useArt,
        child: AlertDialog(
      title: Text(many ? 'Edit ${tracks.length} songs' : 'Edit song info'),
      content: SizedBox(
        width: 560,
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            ArtDropZone(
              onArt: _useArt,
              radius: 6,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  width: 160,
                  height: 160,
                  color: Colors.white10,
                  child: shownArt == null
                      ? const Icon(Icons.music_note, size: 60, color: Colors.white24)
                      : Image.memory(shownArt, fit: BoxFit.cover),
                ),
              ),
            ),
            const SizedBox(height: 6),
            TextButton(onPressed: _pickArt, child: const Text('Choose artwork…')),
            if (canPasteArt)
              const Text('or drop or paste a picture',
                  style: TextStyle(fontSize: 11, color: Colors.white38)),
            if (shownArt != null)
              TextButton(
                onPressed: () => setState(() {
                  _removeArt = true;
                  _newArt = null;
                }),
                child: const Text('Remove artwork'),
              ),
            if (many && _art != null && _newArt == null && !_removeArt)
              const Text('(first song shown)', style: TextStyle(fontSize: 11, color: Colors.white38)),
          ]),
          const SizedBox(width: 18),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final (key, label) in _fields)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: key == 'genre'
                      ? GenreField(controller: _c[key]!, genres: _genres, decoration: _decoration(key, label))
                      : TextField(controller: _c[key], decoration: _decoration(key, label)),
                ),
              if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ]),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Text('Save'),
        ),
      ],
    ));
  }
}

// ------------------------------------------------------------------ duplicates

String _norm(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
    .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
    .trim();

/// Groups of songs that look like the same recording.
List<List<Track>> findDuplicates(List<Track> tracks) {
  final groups = <String, List<Track>>{};
  for (final t in tracks) {
    final title = _norm(t.title);
    if (title.isEmpty) continue;
    final key = '${_norm(t.browseArtist == 'Unknown Artist' ? '' : t.artist)}|$title';
    (groups[key] ??= []).add(t);
  }
  final out = <List<Track>>[];
  for (final g in groups.values) {
    if (g.length < 2) continue;
    // Split by length so different versions (live, remix) stay apart.
    g.sort((a, b) => a.durationMs.compareTo(b.durationMs));
    var cur = <Track>[g.first];
    for (final t in g.skip(1)) {
      if ((t.durationMs - cur.last.durationMs).abs() <= 4000) {
        cur.add(t);
      } else {
        if (cur.length > 1) out.add(cur);
        cur = [t];
      }
    }
    if (cur.length > 1) out.add(cur);
  }
  out.sort((a, b) => a.first.artist.toLowerCase().compareTo(b.first.artist.toLowerCase()));
  return out;
}

/// The copy of a duplicate group worth keeping: the one you rated, then the one
/// you've played most, then the better-quality file, then the one added first.
Track keeperOf(List<Track> group) {
  final sorted = [...group]..sort((a, b) {
      final r = (b.rating ?? -1).compareTo(a.rating ?? -1);
      if (r != 0) return r;
      final p = b.playCount.compareTo(a.playCount);
      if (p != 0) return p;
      final q = b.bitrate.compareTo(a.bitrate);
      if (q != 0) return q;
      final d = a.dateAdded.compareTo(b.dateAdded);
      if (d != 0) return d;
      // "Song.mp3" over "Song 1.mp3" or "Song (2).mp3".
      final l = a.path.length.compareTo(b.path.length);
      return l != 0 ? l : a.path.compareTo(b.path);
    });
  return sorted.first;
}

/// Every copy in [groups] except the one [keeperOf] keeps.
List<Track> extraCopies(List<List<Track>> groups) {
  final out = <Track>[];
  for (final g in groups) {
    final keep = keeperOf(g);
    out.addAll(g.where((t) => t.id != keep.id));
  }
  return out;
}

class DuplicatesView extends StatelessWidget {
  const DuplicatesView({super.key, required this.library, required this.onTrash, required this.onTrashExtras});
  final LibraryStore library;
  final Future<void> Function(List<Track>) onTrash;

  /// Moves every extra copy to the Trash, keeping one of each song.
  final Future<void> Function(List<Track>) onTrashExtras;

  @override
  Widget build(BuildContext context) {
    final groups = findDuplicates(library.tracks);
    final extras = extraCopies(groups);
    const dim = TextStyle(fontSize: 11, color: Colors.white38);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Row(children: [
          const Text('Duplicates', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(width: 12),
          Text('${groups.length} songs appear more than once', style: const TextStyle(color: Colors.white54, fontSize: 12)),
          const Spacer(),
          if (extras.isNotEmpty)
            Tooltip(
              message: 'Keeps the copy you rated or played most, else the best quality one',
              child: FilledButton.tonalIcon(
                icon: const Icon(Icons.delete_sweep_outlined, size: 18),
                label: Text('Remove ${extras.length} Duplicate${extras.length == 1 ? '' : 's'}…'),
                onPressed: () => onTrashExtras(extras),
              ),
            ),
        ]),
      ),
      const Divider(height: 1),
      Expanded(
        child: groups.isEmpty
            ? const Center(child: Text('No duplicates found. 🍋', style: TextStyle(color: Colors.white38)))
            : ListView.builder(
                itemCount: groups.length,
                itemBuilder: (context, i) {
                  final g = groups[i];
                  return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                      child: Text('${g.first.title} — ${g.first.artist}', style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    for (final t in g)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Row(children: [
                          SizedBox(width: 40, child: Text(formatRating(t.rating), style: const TextStyle(color: kLemonColor))),
                          Expanded(child: Text(t.path, style: dim, overflow: TextOverflow.ellipsis)),
                          SizedBox(width: 70, child: Text(t.bitrate > 0 ? '${t.bitrate} kbps' : '', style: dim, textAlign: TextAlign.right)),
                          SizedBox(width: 50, child: Text(formatDuration(t.durationMs), style: dim, textAlign: TextAlign.right)),
                          SizedBox(width: 60, child: Text('${t.playCount} plays', style: dim, textAlign: TextAlign.right)),
                          IconButton(
                            tooltip: 'Move this copy to the $trashName',
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => onTrash([t]),
                          ),
                        ]),
                      ),
                    const Divider(height: 12),
                  ]);
                },
              ),
      ),
    ]);
  }
}
