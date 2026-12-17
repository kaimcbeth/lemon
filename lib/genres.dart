// "Fetch Genres": one agreed-upon genre per album, from three sources.
//
// 1. MusicBrainz genres: voted by its users from a curated list. Used when the
//    album (or the release it belongs to) has any.
// 2. Last.fm top tags: the most coverage, but noisy ("seen live", "favourites"),
//    so only tags that are on MusicBrainz's official genre list count.
// 3. Discogs styles: break a tie between the top genres, and are the last
//    resort when neither of the others knows the album.
//
// Last.fm and Discogs need a key each (Settings → Genres). Without them only
// MusicBrainz is asked.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'library.dart';
import 'musicbrainz.dart';

const _ua = 'Lemon/0.8 ( https://lemonmusic.app )';

/// A genre and how strongly its source backs it (votes or tag weight).
typedef GenreVote = ({String name, int votes});

/// Compares genre names however they're written: "Hip-Hop", "hip hop" and "HipHop" are the same.
String genreKey(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9&]+'), '');

const _upper = {'uk', 'us', 'edm', 'idm', 'ebm', 'r&b', 'dnb', 'nwobhm', 'nyhc', 'ost', 'aor', 'mpb'};

/// MusicBrainz writes genres in lower case; files them like the rest of the library: "post-rock" → "Post-Rock".
String genreTitle(String s) => s.trim().split(' ').map((w) {
      if (_upper.contains(w.toLowerCase())) return w.toUpperCase();
      return w.split('-').map((p) => p.isEmpty ? p : p[0].toUpperCase() + p.substring(1)).join('-');
    }).join(' ');

/// Keeps the votes that are real genres (on [official], MusicBrainz's list), named the way the list
/// names them, most votes first. Votes for the same genre written two ways are added together.
List<GenreVote> filterToGenres(Iterable<GenreVote> votes, Map<String, String> official, {int minVotes = 1}) {
  final out = <String, int>{};
  for (final v in votes) {
    final name = official[genreKey(v.name)];
    if (name == null || v.votes < minVotes) continue;
    out[name] = (out[name] ?? 0) + v.votes;
  }
  return sortVotes([for (final e in out.entries) (name: e.key, votes: e.value)]);
}

/// Most votes first; equal votes keep their order.
List<GenreVote> sortVotes(List<GenreVote> v) {
  final indexed = [for (var i = 0; i < v.length; i++) (i, v[i])];
  indexed.sort((a, b) => b.$2.votes != a.$2.votes ? b.$2.votes.compareTo(a.$2.votes) : a.$1.compareTo(b.$1));
  return [for (final (_, x) in indexed) x];
}

/// The genres level with the top one: within 10% of its votes (so 3 votes vs 3, or a Last.fm 100 vs 95).
List<GenreVote> contenders(List<GenreVote> ranked) {
  if (ranked.isEmpty) return const [];
  final top = ranked.first.votes;
  return ranked.where((v) => v.votes >= top * 0.9).toList();
}

/// Of the tied [tied] genres, the first that Discogs also files the album under (a style, or failing
/// that a broad genre), or null when Discogs doesn't settle it.
String? discogsTiebreak(List<String> tied, List<String> styles, List<String> broad) {
  for (final list in [styles, broad]) {
    final keys = list.map(genreKey).toSet();
    for (final g in tied) {
      if (keys.contains(genreKey(g))) return g;
    }
  }
  return null;
}

/// What was found for one album.
class AlbumGenre {
  AlbumGenre({required this.artist, required this.album, required this.tracks});
  final String artist, album;

  /// Every song in the library on this album: the genre goes on all of them.
  final List<Track> tracks;

  /// The chosen genre (as it will be written), or null when nothing was found.
  String? genre;

  /// The genres in the running, best first (the chosen one included), for picking another.
  List<String> options = const [];

  /// Where [genre] came from, for the list: "MusicBrainz", "Last.fm", "Last.fm (artist)" or "Discogs".
  String source = '';

  /// Discogs broke a tie between the top genres.
  bool tieBroken = false;

  /// Why nothing was found, or what went wrong.
  String? problem;

  bool done = false;

  /// The genre the album's songs have now: the one most of them have.
  String get current {
    final counts = <String, int>{};
    for (final t in tracks) {
      counts[t.genre] = (counts[t.genre] ?? 0) + 1;
    }
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }

  /// Songs whose genre would change.
  List<Track> get changing => genre == null ? const [] : tracks.where((t) => t.genre != genre).toList();
}

/// Groups [selected] by album and widens each group to every song on that album in [library].
/// Songs with no album name can't be looked up and are left out.
List<AlbumGenre> albumsFor(List<Track> selected, Iterable<Track> library) {
  final keys = <String>{for (final t in selected) if (t.album.trim().isNotEmpty) albumKeyOf(t)};
  final byKey = <String, List<Track>>{};
  for (final t in library) {
    final k = albumKeyOf(t);
    if (keys.contains(k)) (byKey[k] ??= []).add(t);
  }
  // Songs not (yet) in the library list still count.
  for (final t in selected) {
    final k = albumKeyOf(t);
    if (keys.contains(k) && !byKey[k]!.any((x) => x.id == t.id)) byKey[k]!.add(t);
  }
  return [
    for (final k in keys)
      AlbumGenre(artist: byKey[k]!.first.browseArtist, album: byKey[k]!.first.album.trim(), tracks: byKey[k]!),
  ];
}

class GenreSourceException implements Exception {
  GenreSourceException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Looks genres up. One instance per run: it remembers MusicBrainz's genre list.
class GenreFetcher {
  GenreFetcher({
    MusicBrainz? musicBrainz,
    this.lastFmKey = '',
    this.discogsToken = '',
    HttpClient? client,
    Uri? lastFmBase,
    Uri? discogsBase,
    this.discogsGap = const Duration(milliseconds: 1100),
    this.cachedGenreList,
    this.onGenreList,
  })  : mb = musicBrainz ?? MusicBrainz(),
        _http = client ?? HttpClient(),
        _lastFmBase = lastFmBase ?? Uri.https('ws.audioscrobbler.com', '/2.0/'),
        _discogsBase = discogsBase ?? Uri.https('api.discogs.com', '/');

  final MusicBrainz mb;
  final String lastFmKey, discogsToken;
  final HttpClient _http;
  final Uri _lastFmBase, _discogsBase;

  /// Discogs allows 60 requests a minute.
  final Duration discogsGap;

  /// MusicBrainz's genre list from an earlier run (one name per line), used instead of downloading it again.
  final String? cachedGenreList;

  /// Called with the genre list when it had to be downloaded, so it can be kept for next time.
  final void Function(String list)? onGenreList;

  bool get hasLastFm => lastFmKey.trim().isNotEmpty;
  bool get hasDiscogs => discogsToken.trim().isNotEmpty;

  Map<String, String>? _official;
  Map<String, String> _library = const {};

  /// Prefer the spelling already used in the library ("Hip-Hop" over "Hip Hop").
  void useLibrarySpellings(Iterable<String> genres) {
    _library = {for (final g in genres) if (g.trim().isNotEmpty) genreKey(g): g.trim()};
  }

  String _spell(String name) => _library[genreKey(name)] ?? genreTitle(name);

  /// MusicBrainz's official genres, by [genreKey].
  Future<Map<String, String>> officialGenres() async {
    if (_official != null) return _official!;
    var text = cachedGenreList;
    if (text == null || text.trim().isEmpty) {
      text = await mb.genreList();
      onGenreList?.call(text);
    }
    return _official = {
      for (final l in const LineSplitter().convert(text))
        if (l.trim().isNotEmpty) genreKey(l): l.trim(),
    };
  }

  /// Finds the genre for [a] and fills it in.
  Future<void> fetch(AlbumGenre a) async {
    try {
      await _fetch(a);
    } catch (e) {
      a.problem = '$e';
    }
    a.done = true;
  }

  Future<void> _fetch(AlbumGenre a) async {
    final official = await officialGenres();
    var source = '';
    var ranked = <GenreVote>[];

    // 1. MusicBrainz: the album's own votes, plus its release's.
    try {
      ranked = await _musicBrainz(a);
      if (ranked.isNotEmpty) source = 'MusicBrainz';
    } on MusicBrainzException {
      if (!hasLastFm && !hasDiscogs) rethrow;
    }

    // 2. Last.fm tags that are real genres: the album's, or failing that the artist's.
    if (ranked.isEmpty && hasLastFm) {
      ranked = filterToGenres(await lastFmTags(a.artist, album: a.album), official, minVotes: 5);
      if (ranked.isNotEmpty) {
        source = 'Last.fm';
      } else {
        ranked = filterToGenres(await lastFmTags(a.artist), official, minVotes: 5);
        if (ranked.isNotEmpty) source = 'Last.fm (artist)';
      }
    }

    // 3. Discogs: breaks a tie at the top, or is all there is.
    final tied = contenders(ranked);
    if (hasDiscogs && (ranked.isEmpty || tied.length > 1)) {
      final (styles, broad) = await discogsStyles(a.artist, a.album);
      if (ranked.isEmpty) {
        ranked = filterToGenres([for (final s in styles) (name: s, votes: 1)], official);
        if (ranked.isEmpty) ranked = filterToGenres([for (final s in broad) (name: s, votes: 1)], official);
        if (ranked.isNotEmpty) source = 'Discogs';
      } else {
        final pick = discogsTiebreak([for (final t in tied) t.name], styles, broad);
        if (pick != null && pick != ranked.first.name) {
          final winner = ranked.firstWhere((v) => v.name == pick);
          ranked = [winner, ...ranked.where((v) => v.name != pick)];
        }
        a.tieBroken = pick != null;
      }
    }

    if (ranked.isEmpty) {
      a.problem = hasLastFm || hasDiscogs ? 'No genre found' : 'No genre on MusicBrainz';
      return;
    }
    final names = <String>[];
    for (final v in ranked) {
      final n = _spell(v.name);
      if (!names.contains(n)) names.add(n);
    }
    a.options = names.take(6).toList();
    a.genre = a.options.first;
    a.source = source;
  }

  Future<List<GenreVote>> _musicBrainz(AlbumGenre a) async {
    // Songs matched with MusicBrainz already know their release.
    final ids = <String, int>{};
    for (final t in a.tracks) {
      if (t.mbAlbumId.isNotEmpty) ids[t.mbAlbumId] = (ids[t.mbAlbumId] ?? 0) + 1;
    }
    String releaseId = '', groupId = '';
    if (ids.isNotEmpty) {
      releaseId = (ids.entries.toList()..sort((x, y) => y.value.compareTo(x.value))).first.key;
    } else {
      final found = pickRelease(await mb.searchReleases(a.artist, a.album), a.album, a.tracks.length);
      if (found == null) return const [];
      releaseId = found.id;
      groupId = found.releaseGroupId;
    }
    final (fromRelease, rg) = await mb.releaseGenres(releaseId);
    if (groupId.isEmpty) groupId = rg;
    final fromGroup = groupId.isEmpty ? const <GenreVote>[] : await mb.releaseGroupGenres(groupId);
    final sum = <String, int>{};
    for (final v in [...fromGroup, ...fromRelease]) {
      sum[v.name] = (sum[v.name] ?? 0) + v.votes;
    }
    return sortVotes([for (final e in sum.entries) (name: e.key, votes: e.value)]);
  }

  /// Last.fm's top tags for an album, or for the artist when [album] is null. Empty when Last.fm doesn't know it.
  Future<List<GenreVote>> lastFmTags(String artist, {String? album}) async {
    final q = {
      'method': album == null ? 'artist.gettoptags' : 'album.gettoptags',
      'artist': artist,
      if (album != null) 'album': album,
      'autocorrect': '1',
      'api_key': lastFmKey.trim(),
      'format': 'json',
    };
    final (status, body) = await _getText(_lastFmBase.replace(queryParameters: q), const {});
    dynamic j;
    try {
      j = jsonDecode(body);
    } on FormatException {
      throw GenreSourceException("Last.fm sent something Lemon couldn't read.");
    }
    if (j is Map && j['error'] != null) {
      final code = j['error'];
      if (code == 10 || code == 26) throw GenreSourceException('Last.fm didn’t accept the API key. Check it in Settings.');
      if (code == 29) throw GenreSourceException('Last.fm is limiting requests. Try again in a minute.');
      return const []; // 6: not found, and the like.
    }
    if (status != 200) throw GenreSourceException('Last.fm answered with an error ($status).');
    final tags = j['toptags']?['tag'];
    final list = tags is List ? tags : (tags is Map ? [tags] : const []);
    return [
      for (final t in list)
        if (t is Map && t['name'] is String) (name: t['name'] as String, votes: _int(t['count'])),
    ];
  }

  DateTime _lastDiscogs = DateTime(0);

  /// Discogs' styles and broad genres for the album (its master release, or failing that a release).
  Future<(List<String>, List<String>)> discogsStyles(String artist, String album) async {
    for (final type in ['master', 'release']) {
      final wait = discogsGap - DateTime.now().difference(_lastDiscogs);
      if (!wait.isNegative) await Future<void>.delayed(wait);
      _lastDiscogs = DateTime.now();
      final uri = _discogsBase.resolve('database/search').replace(
          queryParameters: {'type': type, 'artist': artist, 'release_title': album, 'per_page': '5'});
      final (status, body) = await _getText(uri, {'Authorization': 'Discogs token=${discogsToken.trim()}'});
      if (status == 401) throw GenreSourceException('Discogs didn’t accept the token. Check it in Settings.');
      if (status == 429) throw GenreSourceException('Discogs is limiting requests. Try again in a minute.');
      if (status != 200) throw GenreSourceException('Discogs answered with an error ($status).');
      final results = (jsonDecode(body)['results'] as List?) ?? const [];
      final hit = pickDiscogsResult(results, artist, album);
      if (hit != null) {
        List<String> strings(dynamic v) => v is List ? v.whereType<String>().toList() : const [];
        return (strings(hit['style']), strings(hit['genre']));
      }
    }
    return (const <String>[], const <String>[]);
  }

  Future<(int, String)> _getText(Uri uri, Map<String, String> headers) async {
    try {
      final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      return (res.statusCode, body);
    } on GenreSourceException {
      rethrow;
    } catch (_) {
      throw GenreSourceException("${uri.host.contains('discogs') ? 'Discogs' : 'Last.fm'} isn't answering. Check you're online.");
    }
  }
}

int _int(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

/// The search result that is this album: titles of Discogs results read "Artist - Album".
Map<String, dynamic>? pickDiscogsResult(List<dynamic> results, String artist, String album) {
  for (final r in results) {
    if (r is! Map<String, dynamic>) continue;
    final title = '${r['title'] ?? ''}';
    final dash = title.indexOf(' - ');
    final name = dash < 0 ? title : title.substring(dash + 3);
    if (titleSimilarity(name, album) >= 0.6) return r;
  }
  return null;
}

/// The MusicBrainz release that is this album, or null when none is a close enough match.
MbRelease? pickRelease(List<MbRelease> found, String album, int songCount) {
  final close = found.where((r) => r.score >= 80 && titleSimilarity(r.title, album) >= 0.6).toList();
  if (close.isEmpty) return null;
  return rankReleases(close, songCount).first;
}
