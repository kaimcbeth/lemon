import 'package:flutter/material.dart';

import '../library.dart';
import 'skin.dart';

/// Every genre in [tracks], A to Z, once each (case-insensitively), without blanks.
List<String> libraryGenres(Iterable<Track> tracks) {
  final byLower = <String, String>{};
  for (final t in tracks) {
    final g = t.genre.trim();
    if (g.isNotEmpty) byLower.putIfAbsent(g.toLowerCase(), () => g);
  }
  return byLower.values.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
}

/// The genres to offer while [typed] is in the box: all of them when it's empty, otherwise the ones that
/// contain it, those starting with it first. A genre exactly matching what's typed isn't offered again.
List<String> genreSuggestions(List<String> genres, String typed) {
  final q = typed.trim().toLowerCase();
  if (q.isEmpty) return genres;
  final starts = <String>[], contains = <String>[];
  for (final g in genres) {
    final l = g.toLowerCase();
    if (l == q) continue;
    if (l.startsWith(q)) {
      starts.add(g);
    } else if (l.contains(q)) {
      contains.add(g);
    }
  }
  return [...starts, ...contains];
}

/// A text field for a genre that suggests the genres already in the library as you type.
class GenreField extends StatefulWidget {
  const GenreField({
    super.key,
    required this.controller,
    required this.genres,
    this.decoration = const InputDecoration(labelText: 'Genre', isDense: true),
    this.autofocus = false,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final List<String> genres;
  final InputDecoration decoration;
  final bool autofocus;
  final VoidCallback? onSubmitted;

  @override
  State<GenreField> createState() => _GenreFieldState();
}

class _GenreFieldState extends State<GenreField> {
  final _focus = FocusNode();

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<String>(
      textEditingController: widget.controller,
      focusNode: _focus,
      optionsBuilder: (v) => genreSuggestions(widget.genres, v.text),
      fieldViewBuilder: (context, controller, focus, _) => TextField(
        controller: controller,
        focusNode: focus,
        autofocus: widget.autofocus,
        decoration: widget.decoration,
        // Enter keeps what's typed; a suggestion is only used when it's clicked.
        onSubmitted: (_) => widget.onSubmitted?.call(),
      ),
      optionsViewBuilder: (context, onSelected, options) {
        final list = options.toList();
        return Align(
          alignment: Alignment.topLeft,
          child: Material(
            elevation: 6,
            color: Skin.popup(const Color(0xFF2C2C2E)),
            borderRadius: BorderRadius.circular(6),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 220, maxWidth: 320),
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(vertical: 4),
                shrinkWrap: true,
                itemCount: list.length,
                itemBuilder: (context, i) {
                  return InkWell(
                    onTap: () => onSelected(list[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      child: Text(list[i], style: const TextStyle(fontSize: 13)),
                    ),
                  );
                },
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Changes the genre of [tracks]. With [renaming] it renames that genre across the library (the songs
/// passed are every song with it); renaming to a genre that already exists merges the two.
/// Returns the new genre, or null if nothing changed.
Future<String?> showGenreDialog(BuildContext context, LibraryStore library, List<Track> tracks, {String? renaming}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _GenreDialog(library: library, tracks: tracks, renaming: renaming),
  );
}

class _GenreDialog extends StatefulWidget {
  const _GenreDialog({required this.library, required this.tracks, this.renaming});
  final LibraryStore library;
  final List<Track> tracks;
  final String? renaming;

  @override
  State<_GenreDialog> createState() => _GenreDialogState();
}

class _GenreDialogState extends State<_GenreDialog> {
  late final TextEditingController _c;
  late final List<String> _genres = libraryGenres(widget.library.tracks);
  bool _saving = false;
  String? _error;

  int get _count => widget.tracks.length;
  String get _songs => '$_count song${_count == 1 ? '' : 's'}';

  @override
  void initState() {
    super.initState();
    final current = widget.tracks.map((t) => t.genre).toSet();
    _c = TextEditingController(text: current.length == 1 ? current.first : '')..addListener(() => setState(() {}));
    _c.selection = TextSelection(baseOffset: 0, extentOffset: _c.text.length);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// The existing genre that matches what's typed apart from capitals, if any.
  String? get _existing {
    final l = _c.text.trim().toLowerCase();
    return _genres.where((g) => g.toLowerCase() == l).firstOrNull;
  }

  Future<void> _save() async {
    if (_saving) return;
    var genre = _c.text.trim();
    // Typing "rock" when "Rock" exists files the songs under "Rock", unless you're fixing that genre's capitals.
    final existing = _existing;
    if (existing != null && existing.toLowerCase() != widget.renaming?.toLowerCase()) genre = existing;
    final changed = widget.tracks.where((t) => t.genre != genre).toList();
    if (changed.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final paths = changed.map((t) => t.path).toList();
    final failed = await widget.library.writeTags(
        'the genre of ${paths.length == 1 ? '“${changed.first.title}”' : '${paths.length} songs'}',
        [for (final p in paths) (p, {'genre': genre})]);
    if (!mounted) return;
    if (failed > 0) {
      setState(() {
        _saving = false;
        _error = "Couldn't save $failed file${failed == 1 ? '' : 's'}. The others now have the new genre.";
      });
    } else {
      Navigator.pop(context, genre);
    }
  }

  @override
  Widget build(BuildContext context) {
    final renaming = widget.renaming;
    final unknown = renaming != null && renaming.isEmpty;
    final title = renaming == null
        ? (_count == 1 ? 'Set Genre' : 'Set Genre for $_songs')
        : unknown
            ? 'Set Genre for Unknown Genre'
            : 'Rename “$renaming”';
    final typed = _c.text.trim();
    final existing = _existing;
    final merging = renaming != null && existing != null && existing.toLowerCase() != renaming.toLowerCase();
    final dim = TextStyle(fontSize: 12, color: Skin.white54);
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          GenreField(
            controller: _c,
            genres: _genres,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Genre',
              isDense: true,
              hintText: renaming == null ? 'Type a genre or pick one' : 'New name',
            ),
            onSubmitted: _save,
          ),
          const SizedBox(height: 10),
          Text(
            merging
                ? 'Moves all $_songs into “$existing”, which already exists.'
                : typed.isEmpty
                    ? 'Leaves $_songs with no genre (Unknown Genre).'
                    : renaming != null && !unknown
                        ? 'Changes the genre of all $_songs, in the files too.'
                        : 'Changes the genre of $_songs, in the files too.',
            style: dim,
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Skin.red)),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(merging ? 'Merge' : (renaming != null && !unknown ? 'Rename' : 'Save')),
        ),
      ],
    );
  }
}
