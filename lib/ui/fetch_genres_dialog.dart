import 'package:flutter/material.dart';

import '../genres.dart';
import '../library.dart';
import '../musicbrainz.dart';
import '../tags.dart';
import 'genre_dialog.dart';
import 'widgets.dart';

/// Settings keys for the two optional sources.
const kLastFmKeySetting = 'lastfm_api_key';
const kDiscogsTokenSetting = 'discogs_token';
const _genreListSetting = 'mb_genre_list';

/// "Fetch Genres": looks up one genre per album for the albums of [tracks], shows what it found,
/// and writes it to every song on each album you leave ticked. Nothing changes until you press Apply.
Future<void> showFetchGenresDialog(BuildContext context, LibraryStore library, List<Track> tracks) {
  return showDialog(context: context, builder: (_) => FetchGenresDialog(library: library, tracks: tracks));
}

class FetchGenresDialog extends StatefulWidget {
  const FetchGenresDialog({super.key, required this.library, required this.tracks, this.fetcher});
  final LibraryStore library;
  final List<Track> tracks;

  /// For tests: looks genres up instead of the real services.
  final GenreFetcher? fetcher;

  @override
  State<FetchGenresDialog> createState() => _FetchGenresDialogState();
}

class _FetchGenresDialogState extends State<FetchGenresDialog> {
  late final List<AlbumGenre> _albums = albumsFor(widget.tracks, widget.library.tracks)
    ..sort((a, b) => '${a.artist} ${a.album}'.toLowerCase().compareTo('${b.artist} ${b.album}'.toLowerCase()));
  late final int _skipped = widget.tracks.where((t) => t.album.trim().isEmpty).length;
  late final GenreFetcher _fetcher = widget.fetcher ?? _makeFetcher();
  final _ticked = <AlbumGenre>{};
  bool _running = true, _stopped = false, _applying = false;
  String? _status, _error;

  GenreFetcher _makeFetcher() {
    final lib = widget.library;
    final mb = MusicBrainz();
    mb.onRetry = () {
      if (mounted) setState(() => _status = 'MusicBrainz is busy. Trying again…');
    };
    return GenreFetcher(
      musicBrainz: mb,
      lastFmKey: lib.getSetting(kLastFmKeySetting) ?? '',
      discogsToken: lib.getSetting(kDiscogsTokenSetting) ?? '',
      cachedGenreList: lib.getSetting(_genreListSetting),
      onGenreList: (list) => lib.setSetting(_genreListSetting, list),
    );
  }

  @override
  void initState() {
    super.initState();
    _fetcher.useLibrarySpellings(libraryGenres(widget.library.tracks));
    _run();
  }

  Future<void> _run() async {
    for (final a in _albums) {
      if (_stopped || !mounted) break;
      setState(() => _status = null);
      await _fetcher.fetch(a);
      if (!mounted) return;
      // A broken key or no connection would fail every album the same way: stop and say so.
      if (a.problem != null && a.genre == null && _isFatal(a.problem!)) {
        setState(() {
          _error = a.problem;
          a.problem = null;
          a.done = false;
          _running = false;
        });
        return;
      }
      setState(() {
        if (a.genre != null && a.changing.isNotEmpty) _ticked.add(a);
      });
    }
    if (mounted) {
      setState(() {
        _running = false;
        _status = null;
      });
    }
  }

  bool _isFatal(String p) =>
      p.contains('Settings') || p.contains('online') || p.contains('limiting') || p.contains('busy') || p.contains("isn't answering");

  Future<void> _apply() async {
    final jobs = <(String, Map<String, String>)>[];
    for (final a in _ticked) {
      for (final t in a.changing) {
        jobs.add((t.path, {'genre': a.genre!}));
      }
    }
    if (jobs.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      _applying = true;
      _error = null;
    });
    final failed = await writeFieldsInBackground(jobs);
    await widget.library.addFiles([for (final (p, _) in jobs) p]);
    if (!mounted) return;
    if (failed > 0) {
      setState(() {
        _applying = false;
        _error = "Couldn't save $failed file${failed == 1 ? '' : 's'}. The others now have their new genre.";
      });
    } else {
      Navigator.pop(context);
    }
  }

  int get _songsToChange => _ticked.fold(0, (n, a) => n + a.changing.length);

  @override
  Widget build(BuildContext context) {
    const dim = TextStyle(fontSize: 12, color: Colors.white54);
    final done = _albums.where((a) => a.done).length;
    final sources = [
      'MusicBrainz',
      if (_fetcher.hasLastFm) 'Last.fm',
      if (_fetcher.hasDiscogs) 'Discogs',
    ];
    return AlertDialog(
      title: Text(_albums.length == 1 ? 'Fetch Genre' : 'Fetch Genres for ${_albums.length} Albums'),
      content: SizedBox(
        width: 560,
        height: 420,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(
            _running
                ? 'Looking up ${done + 1 > _albums.length ? _albums.length : done + 1} of ${_albums.length} on ${sources.join(', ')}…'
                : 'One genre per album, written to every song on it. Untick any you want to leave alone.',
            style: dim,
          ),
          if (!_fetcher.hasLastFm || !_fetcher.hasDiscogs)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                  'Add a ${!_fetcher.hasLastFm ? 'Last.fm API key' : ''}${!_fetcher.hasLastFm && !_fetcher.hasDiscogs ? ' and a ' : ''}'
                  '${!_fetcher.hasDiscogs ? 'Discogs token' : ''} in Settings to find genres for more albums.',
                  style: dim),
            ),
          if (_skipped > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('$_skipped song${_skipped == 1 ? ' has' : 's have'} no album name and ${_skipped == 1 ? 'was' : 'were'} left out.',
                  style: dim),
            ),
          if (_status != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_status!, style: dim)),
          const SizedBox(height: 8),
          if (_running) LinearProgressIndicator(value: _albums.isEmpty ? null : done / _albums.length, minHeight: 2),
          const SizedBox(height: 4),
          Expanded(
            child: _albums.isEmpty
                ? const Center(child: Text('These songs have no album name to look up.', style: dim))
                : ListView.builder(itemCount: _albums.length, itemBuilder: (context, i) => _row(_albums[i])),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.redAccent)),
          ],
        ]),
      ),
      actions: [
        if (_running)
          TextButton(
            onPressed: _stopped ? null : () => setState(() => _stopped = true),
            child: const Text('Stop'),
          ),
        TextButton(onPressed: _applying ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _running || _applying || _ticked.isEmpty ? null : _apply,
          child: _applying
              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(_ticked.isEmpty ? 'Apply' : 'Apply to $_songsToChange Song${_songsToChange == 1 ? '' : 's'}'),
        ),
      ],
    );
  }

  Widget _row(AlbumGenre a) {
    const dim = TextStyle(fontSize: 12, color: Colors.white54);
    final current = a.current.isEmpty ? 'No genre' : a.current;
    Widget trailing;
    if (!a.done) {
      trailing = Text(_running ? '…' : 'Not looked up', style: dim);
    } else if (a.genre == null) {
      trailing = Text(a.problem ?? 'No genre found', style: dim, maxLines: 2, overflow: TextOverflow.ellipsis);
    } else if (a.options.length > 1) {
      trailing = DropdownButton<String>(
        value: a.genre,
        isDense: true,
        isExpanded: true,
        underline: const SizedBox(),
        style: const TextStyle(fontSize: 13, color: kLemonColor),
        items: [
          for (final o in a.options) DropdownMenuItem(value: o, child: Text(o, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: _applying
            ? null
            : (v) => setState(() {
                  a.genre = v;
                  if (a.changing.isNotEmpty) _ticked.add(a);
                }),
      );
    } else {
      trailing = Text(a.genre!, style: const TextStyle(fontSize: 13, color: kLemonColor), overflow: TextOverflow.ellipsis);
    }
    final source = a.genre == null ? '' : ' · ${a.source}${a.tieBroken ? ', tie settled by Discogs' : ''}';
    final same = a.genre != null && a.changing.isEmpty;
    return Row(children: [
      Checkbox(
        value: _ticked.contains(a),
        onChanged: a.genre == null || same || _applying
            ? null
            : (v) => setState(() => v == true ? _ticked.add(a) : _ticked.remove(a)),
      ),
      Expanded(
        flex: 5,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a.album, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          Text(
              '${a.artist} · ${a.tracks.length} song${a.tracks.length == 1 ? '' : 's'} · now $current$source'
              '${same ? ' · already set' : ''}',
              maxLines: 1, overflow: TextOverflow.ellipsis, style: dim),
        ]),
      ),
      const SizedBox(width: 8),
      SizedBox(width: 170, child: Align(alignment: Alignment.centerLeft, child: trailing)),
    ]);
  }
}
