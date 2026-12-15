import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../library.dart';
import '../musicbrainz.dart';
import '../tags.dart';
import 'widgets.dart';

/// "Match with MusicBrainz": find the release, review the changes, apply.
/// Nothing is written until you press Apply.
Future<void> showMusicBrainzDialog(BuildContext context, LibraryStore library, List<Track> tracks) {
  return showDialog(context: context, builder: (_) => _MbDialog(library: library, tracks: tracks));
}

enum _Step { search, review, applying }

class _MbDialog extends StatefulWidget {
  const _MbDialog({required this.library, required this.tracks});
  final LibraryStore library;
  final List<Track> tracks;

  @override
  State<_MbDialog> createState() => _MbDialogState();
}

class _MbDialogState extends State<_MbDialog> {
  final _mb = MusicBrainz();
  late final bool _single = widget.tracks.length == 1;
  late final _artist = TextEditingController(text: _mostCommon((t) => t.albumArtist.isNotEmpty ? t.albumArtist : t.artist));
  late final _title =
      TextEditingController(text: _single ? widget.tracks.first.title : _mostCommon((t) => t.album));
  _Step _step = _Step.search;
  bool _busy = false;
  String? _error;
  List<MbRelease> _results = [];
  MbReleaseDetail? _detail;
  List<int?> _match = [];
  Uint8List? _cover;
  bool _coverLoading = false;

  // What to change.
  bool _doTitles = true, _doArtists = true, _doAlbum = true, _doYear = true, _doNumbers = true, _doCover = true;

  String _mostCommon(String Function(Track) f) {
    final counts = <String, int>{};
    for (final t in widget.tracks) {
      final v = f(t).trim();
      if (v.isNotEmpty) counts[v] = (counts[v] ?? 0) + 1;
    }
    if (counts.isEmpty) return '';
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }

  /// Shown while Lemon waits for a busy MusicBrainz and tries again.
  String? _status;

  @override
  void initState() {
    super.initState();
    _mb.onRetry = () {
      if (mounted) setState(() => _status = 'MusicBrainz is busy. Trying again…');
    };
    _search();
  }

  @override
  void dispose() {
    _artist.dispose();
    _title.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var r = _single
          ? await _mb.searchRecording(_artist.text, _title.text)
          : await _mb.searchReleases(_artist.text, _title.text);
      if (!_single) r = rankReleases(r, widget.tracks.length);
      if (!mounted) return;
      setState(() {
        _results = r;
        if (r.isEmpty) _error = 'Nothing found. Try fewer or different words.';
      });
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _choose(MbRelease r) async {
    setState(() {
      _busy = true;
      _error = null;
      _cover = null;
    });
    try {
      final d = await _mb.release(r);
      List<int?> match;
      if (_single && r.matchedTrack != null) {
        final i = d.tracks.indexWhere((t) => t.disc == r.matchedTrack!.disc && t.number == r.matchedTrack!.number);
        match = [i >= 0 ? i : matchTracks(widget.tracks, d.tracks).first];
      } else {
        match = matchTracks(widget.tracks, d.tracks);
      }
      if (!mounted) return;
      setState(() {
        _detail = d;
        _match = match;
        _step = _Step.review;
        _coverLoading = true;
      });
      final groupId = r.releaseGroupId.isNotEmpty ? r.releaseGroupId : d.release.releaseGroupId;
      final art = await _mb.coverArt(r.id) ?? (groupId.isEmpty ? null : await _mb.coverArt(groupId, group: true));
      if (mounted) {
        setState(() {
          _cover = art;
          _coverLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = _friendly(e));
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = null;
        });
      }
    }
  }

  static String _friendly(Object e) =>
      e is MusicBrainzException ? e.message : "Something went wrong talking to MusicBrainz. Try again in a moment.";

  Map<String, String> _changesFor(int i) {
    final j = _match[i];
    final d = _detail;
    if (j == null || d == null) return {};
    final t = d.tracks[j];
    final rel = d.release;
    return {
      if (_doTitles) 'title': t.title,
      if (_doArtists) 'artist': t.artist,
      if (_doAlbum) 'album': rel.title,
      if (_doAlbum) 'album_artist': rel.artist,
      if (_doYear && rel.year.isNotEmpty) 'year': rel.year,
      if (_doNumbers) 'track_no': '${t.number}',
      if (_doNumbers && d.discCount > 1) 'disc_no': '${t.disc}',
    };
  }

  Future<void> _apply() async {
    setState(() {
      _step = _Step.applying;
      _error = null;
    });
    final jobs = <(String, Map<String, String>)>[];
    for (var i = 0; i < widget.tracks.length; i++) {
      final c = _changesFor(i);
      if (c.isNotEmpty || (_doCover && _cover != null && _match[i] != null)) jobs.add((widget.tracks[i].path, c));
    }
    final art = _doCover ? _cover : null;
    final int failed;
    try {
      failed = await Isolate.run(() {
        var n = 0;
        for (final (path, fields) in jobs) {
          try {
            if (!writeFieldsAny(path, fields, picture: art)) n++;
          } catch (_) {
            n++; // A file that's gone or unreadable shouldn't stop the rest.
          }
        }
        return n;
      });
      await widget.library.addFiles(widget.tracks.map((t) => t.path).toList());
    } catch (e) {
      // Never leave the dialog stuck on "Saving…".
      if (mounted) {
        setState(() {
          _step = _Step.review;
          _error = "Couldn't finish saving the changes. Try Apply again.";
        });
      }
      return;
    }
    if (!mounted) return;
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(failed == 0
          ? 'Updated ${jobs.length} song${jobs.length == 1 ? '' : 's'} from MusicBrainz.'
          : "Updated ${jobs.length - failed} songs; couldn't save $failed."),
    ));
  }

  // ------------------------------------------------------------ build

  Widget _searchStep() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: TextField(controller: _artist, decoration: const InputDecoration(labelText: 'Artist', isDense: true))),
        const SizedBox(width: 10),
        Expanded(
          child: TextField(
            controller: _title,
            decoration: InputDecoration(labelText: _single ? 'Song' : 'Album', isDense: true),
            onSubmitted: (_) => _search(),
          ),
        ),
        const SizedBox(width: 10),
        FilledButton.tonal(onPressed: _busy ? null : _search, child: const Text('Search')),
      ]),
      const SizedBox(height: 12),
      Text(
        _single
            ? 'Pick the release this song is from.'
            : 'Pick the release that matches your ${widget.tracks.length} songs. Ones with the same number of tracks come first, then bigger ones (like deluxe editions) that can hold them all.',
        style: const TextStyle(fontSize: 12, color: Colors.white54),
      ),
      const SizedBox(height: 6),
      SizedBox(
        height: 340,
        child: _busy
            ? Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(),
                  if (_status != null) ...[
                    const SizedBox(height: 12),
                    Text(_status!, style: const TextStyle(fontSize: 12, color: Colors.white54)),
                  ],
                ]),
              )
            : _results.isEmpty
                ? Center(child: Text(_error ?? '', style: const TextStyle(color: Colors.white54)))
                : ListView.separated(
                    itemCount: _results.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, i) {
                      final r = _results[i];
                      final sameCount = !_single && r.trackCount == widget.tracks.length;
                      return ListTile(
                        dense: true,
                        leading: _Thumb(future: _mb.thumbnail(r), sameCount: sameCount),
                        title: Text(
                          _single && r.matchedTrack != null ? '${r.matchedTrack!.title} — on “${r.title}”' : r.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(r.summary,
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
                        onTap: () => _choose(r),
                      );
                    },
                  ),
      ),
      if (_error != null && _results.isNotEmpty)
        Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
    ]);
  }

  Widget _check(String label, bool v, ValueChanged<bool> on) => InkWell(
        onTap: () => setState(() => on(!v)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Checkbox(value: v, onChanged: (x) => setState(() => on(x ?? false)), visualDensity: VisualDensity.compact),
          Text(label, style: const TextStyle(fontSize: 13)),
          const SizedBox(width: 6),
        ]),
      );

  Widget _reviewStep() {
    final d = _detail!;
    final matched = _match.where((m) => m != null).length;
    const dim = TextStyle(fontSize: 12, color: Colors.white54);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 96,
            height: 96,
            color: Colors.white10,
            child: _coverLoading
                ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                : _cover == null
                    ? const Center(child: Text('No cover art', style: dim, textAlign: TextAlign.center))
                    : Image.memory(_cover!, fit: BoxFit.cover),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(d.release.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            Text(d.release.summary, style: dim),
            const SizedBox(height: 6),
            Text('Matched $matched of ${widget.tracks.length} songs. Unmatched songs are left alone.',
                style: TextStyle(fontSize: 12, color: matched == widget.tracks.length ? Colors.greenAccent : Colors.orangeAccent)),
          ]),
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(children: [
        _check('Song titles', _doTitles, (v) => _doTitles = v),
        _check('Artists', _doArtists, (v) => _doArtists = v),
        _check('Album', _doAlbum, (v) => _doAlbum = v),
        _check('Year', _doYear, (v) => _doYear = v),
        _check('Track numbers', _doNumbers, (v) => _doNumbers = v),
        if (_cover != null) _check('Cover art', _doCover, (v) => _doCover = v),
      ]),
      if (_error != null) Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
      const Divider(),
      SizedBox(
        height: 260,
        child: ListView.builder(
          itemCount: widget.tracks.length,
          itemBuilder: (context, i) {
            final t = widget.tracks[i];
            final j = _match[i];
            final m = j == null ? null : d.tracks[j];
            final newTitle = m == null ? null : (_doTitles ? m.title : t.title);
            final changed = m != null && newTitle != t.title;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(children: [
                SizedBox(
                  width: 34,
                  child: Text(m == null ? '' : (_doNumbers ? '${m.number}' : '${t.trackNo ?? ''}'),
                      style: dim, textAlign: TextAlign.right),
                ),
                const SizedBox(width: 10),
                Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                const Icon(Icons.arrow_right_alt, size: 16, color: Colors.white38),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    m == null ? 'No match — left unchanged' : newTitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: m == null ? Colors.orangeAccent : (changed ? kLemonColor : Colors.white70),
                      fontWeight: changed ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(children: [
        const Icon(Icons.auto_fix_high, color: kLemonColor),
        const SizedBox(width: 8),
        Text(_step == _Step.search ? 'Match with MusicBrainz' : 'Review changes'),
      ]),
      content: SizedBox(
        width: 640,
        child: switch (_step) {
          _Step.search => _searchStep(),
          _Step.review => _reviewStep(),
          _Step.applying => const SizedBox(
              height: 120,
              child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('Saving…'),
              ])),
            ),
        },
      ),
      actions: [
        if (_step == _Step.review)
          TextButton(
              onPressed: () => setState(() {
                    _step = _Step.search;
                    _error = null;
                  }),
              child: const Text('Back')),
        TextButton(
            onPressed: _step == _Step.applying ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        if (_step == _Step.review)
          FilledButton(
            onPressed: _match.every((m) => m == null) ? null : _apply,
            child: const Text('Apply'),
          ),
      ],
    );
  }
}

/// A release's cover in the results list: a disc while it loads or if there's
/// none, with a lemon tick when the track count matches your songs.
class _Thumb extends StatelessWidget {
  const _Thumb({required this.future, required this.sameCount});
  final Future<Uint8List?> future;
  final bool sameCount;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 48,
      height: 48,
      child: Stack(clipBehavior: Clip.none, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Container(
            width: 48,
            height: 48,
            color: Colors.white10,
            child: FutureBuilder<Uint8List?>(
              future: future,
              builder: (context, snap) {
                final bytes = snap.data;
                if (bytes == null) return const Icon(Icons.album, color: Colors.white24, size: 28);
                return Image.memory(bytes,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 144,
                    errorBuilder: (_, __, ___) => const Icon(Icons.album, color: Colors.white24, size: 28));
              },
            ),
          ),
        ),
        if (sameCount)
          const Positioned(
            right: -4,
            bottom: -4,
            child: DecoratedBox(
              decoration: BoxDecoration(color: Color(0xFF2B2A26), shape: BoxShape.circle),
              child: Icon(Icons.check_circle, color: kLemonColor, size: 18),
            ),
          ),
      ]),
    );
  }
}
