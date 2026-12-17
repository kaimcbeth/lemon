// MusicBrainz lookups (only when you ask): find the release your songs
// belong to and propose corrected tags and cover art.
// API docs: https://musicbrainz.org/doc/MusicBrainz_API (max ~1 request/second,
// and every request must identify the app).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'library.dart';

const _ua = 'Lemon/0.6 ( https://lemonmusic.app )';

class MbRelease {
  MbRelease({
    required this.id,
    required this.title,
    required this.artist,
    this.date = '',
    this.country = '',
    this.format = '',
    this.trackCount = 0,
    this.type = '',
    this.score = 0,
    this.matchedTrack,
    this.releaseGroupId = '',
  });

  /// The album this release is a version of (for cover art when this exact
  /// release has none).
  final String releaseGroupId;
  final String id, title, artist, date, country, format, type;
  final int trackCount, score;

  /// For single-song searches: which track on this release is the song.
  final MbTrack? matchedTrack;

  String get year => date.length >= 4 ? date.substring(0, 4) : date;
  String get summary =>
      [artist, if (year.isNotEmpty) year, if (country.isNotEmpty) country, if (format.isNotEmpty) format,
          '$trackCount tracks', if (type.isNotEmpty) type]
          .join(' · ');
}

class MbTrack {
  MbTrack({required this.disc, required this.number, required this.title, required this.artist, this.lengthMs});
  final int disc, number;
  final String title, artist;
  final int? lengthMs;
}

class MbReleaseDetail {
  MbReleaseDetail(this.release, this.tracks, this.discCount);
  final MbRelease release;
  final List<MbTrack> tracks;
  final int discCount;
}

String _credit(dynamic credits) {
  if (credits is! List) return '';
  return credits.map((c) => '${c['name'] ?? c['artist']?['name'] ?? ''}${c['joinphrase'] ?? ''}').join().trim();
}

int _int(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;

String _esc(String s) => s.replaceAll(RegExp(r'([+\-&|!(){}\[\]^"~*?:\\/])'), r'\$1');

/// A MusicBrainz problem, worded for people (no "Exception:" in front).
class MusicBrainzException implements Exception {
  MusicBrainzException(this.message);
  final String message;
  @override
  String toString() => message;
}

class MusicBrainz {
  MusicBrainz(
      {HttpClient? client,
      Uri? base,
      this.minGap = const Duration(milliseconds: 1100),
      this.retryDelay = const Duration(seconds: 2),
      this.attemptTimeout = const Duration(seconds: 15),
      this.giveUpAfter = const Duration(seconds: 60),
      Uri? coverBase})
      : _http = client ?? HttpClient(),
        _base = base ?? Uri.https('musicbrainz.org', '/ws/2/'),
        _coverBase = coverBase ?? Uri.https('coverartarchive.org', '/');
  final HttpClient _http;
  final Uri _base;
  final Uri _coverBase;

  /// Time between requests (MusicBrainz asks for at most one a second).
  final Duration minGap;

  /// First wait after "busy"; doubles each time.
  final Duration retryDelay;

  /// Longest one try may take, start to finish (including reading the answer).
  final Duration attemptTimeout;

  /// After this long, stop retrying and say so, so nothing waits forever.
  final Duration giveUpAfter;

  static const maxAttempts = 4;

  /// Called before each automatic retry (so the app can say it's still trying).
  void Function()? onRetry;

  DateTime _last = DateTime(0);
  Future<void> _queue = Future.value();

  /// Runs requests one after another, a polite gap apart, and tries again a few
  /// times (waiting longer each time) when MusicBrainz is busy or unreachable.
  Future<dynamic> _get(String path, Map<String, String> query, {bool text = false}) {
    final done = Completer<dynamic>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await _getWithRetries(path, query, text: text));
      } catch (e, st) {
        done.completeError(e, st);
      }
    });
    return done.future;
  }

  Future<dynamic> _getWithRetries(String path, Map<String, String> query, {bool text = false}) async {
    final started = DateTime.now();
    var delay = retryDelay;
    for (var attempt = 1;; attempt++) {
      final wait = minGap - DateTime.now().difference(_last);
      if (!wait.isNegative) await Future<void>.delayed(wait);
      _last = DateTime.now();
      Duration? retryAfter;
      try {
        final (status, body, ra) = await _attempt(path, query, text: text).timeout(attemptTimeout);
        if (status == 200) return text ? body : jsonDecode(body);
        if (status != 503 && status != 429 && status < 500) {
          throw MusicBrainzException(status == 404
              ? "MusicBrainz doesn't have that any more. Search again and pick another one."
              : 'MusicBrainz answered with an error ($status).');
        }
        if (ra != null) retryAfter = Duration(seconds: ra.clamp(1, 15));
        if (attempt >= maxAttempts) {
          throw MusicBrainzException('MusicBrainz is very busy right now. Wait a minute and try again.');
        }
      } on MusicBrainzException {
        rethrow;
      } on FormatException {
        throw MusicBrainzException("MusicBrainz sent something Lemon couldn't read. Try again in a moment.");
      } catch (_) {
        // No connection, no answer in time, and the like.
        if (attempt >= maxAttempts) {
          throw MusicBrainzException("MusicBrainz isn't answering. Check you're online and try again in a minute.");
        }
      }
      final pause = retryAfter != null && retryAfter > delay ? retryAfter : delay;
      if (DateTime.now().add(pause).difference(started) > giveUpAfter) {
        throw MusicBrainzException("MusicBrainz isn't answering. Try again in a minute.");
      }
      onRetry?.call();
      await Future<void>.delayed(pause);
      delay *= 2;
    }
  }

  /// One request: status, body and any Retry-After seconds.
  Future<(int, String, int?)> _attempt(String path, Map<String, String> query, {bool text = false}) async {
    final uri = _base.resolve(path).replace(queryParameters: {...query, 'fmt': text ? 'txt' : 'json'});
    final req = await _http.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.acceptHeader, text ? 'text/plain' : 'application/json');
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    return (res.statusCode, body, int.tryParse(res.headers.value('retry-after') ?? ''));
  }

  static MbRelease _release(Map<String, dynamic> r, {MbTrack? track}) {
    final media = (r['media'] as List?) ?? const [];
    final formats = media.map((m) => '${m['format'] ?? ''}').where((f) => f.isNotEmpty).toSet().join(' + ');
    return MbRelease(
      id: r['id'] as String,
      title: (r['title'] as String?) ?? '',
      artist: _credit(r['artist-credit']),
      date: (r['date'] as String?) ?? '',
      country: (r['country'] as String?) ?? '',
      format: formats,
      trackCount: _int(r['track-count'] ?? media.fold<int>(0, (a, m) => a + _int(m['track-count']))),
      type: (r['release-group']?['primary-type'] as String?) ?? '',
      score: _int(r['score']),
      matchedTrack: track,
      releaseGroupId: (r['release-group']?['id'] as String?) ?? '',
    );
  }

  /// Albums matching [album] by [artist].
  Future<List<MbRelease>> searchReleases(String artist, String album) async {
    final q = [
      if (album.trim().isNotEmpty) 'release:"${_esc(album.trim())}"',
      if (artist.trim().isNotEmpty) 'artist:"${_esc(artist.trim())}"',
    ].join(' AND ');
    if (q.isEmpty) return [];
    final j = await _get('release', {'query': q, 'limit': '20'});
    return [for (final r in (j['releases'] as List? ?? const [])) _release(r as Map<String, dynamic>)];
  }

  /// Releases containing the song [title] by [artist] (for single songs).
  Future<List<MbRelease>> searchRecording(String artist, String title) async {
    final q = [
      if (title.trim().isNotEmpty) 'recording:"${_esc(title.trim())}"',
      if (artist.trim().isNotEmpty) 'artist:"${_esc(artist.trim())}"',
    ].join(' AND ');
    if (q.isEmpty) return [];
    final j = await _get('recording', {'query': q, 'limit': '15'});
    final out = <MbRelease>[];
    for (final rec in (j['recordings'] as List? ?? const [])) {
      final recArtist = _credit(rec['artist-credit']);
      for (final rel in (rec['releases'] as List? ?? const [])) {
        final media = (rel['media'] as List?) ?? const [];
        var disc = 1, number = 0;
        if (media.isNotEmpty) {
          disc = _int(media.first['position']);
          final tr = (media.first['track'] as List?) ?? const [];
          if (tr.isNotEmpty) number = _int(tr.first['number']);
        }
        out.add(_release(
          {...rel as Map<String, dynamic>, 'score': rec['score'], if (rel['artist-credit'] == null) 'artist-credit': rec['artist-credit']},
          track: MbTrack(
              disc: disc == 0 ? 1 : disc,
              number: number,
              title: (rec['title'] as String?) ?? '',
              artist: recArtist,
              lengthMs: rec['length'] as int?),
        ));
        if (out.length >= 25) return out;
      }
    }
    return out;
  }

  Future<MbReleaseDetail> release(MbRelease r) async {
    final j = await _get('release/${r.id}', {'inc': 'recordings+artist-credits+release-groups'}) as Map<String, dynamic>;
    final rel = _release(j);
    final albumArtist = rel.artist;
    final tracks = <MbTrack>[];
    final media = (j['media'] as List?) ?? const [];
    for (final m in media) {
      final disc = _int(m['position']);
      for (final t in (m['tracks'] as List? ?? const [])) {
        final credit = _credit(t['artist-credit'] ?? t['recording']?['artist-credit']);
        tracks.add(MbTrack(
          disc: disc == 0 ? 1 : disc,
          number: _int(t['position'] ?? t['number']),
          title: (t['title'] as String?) ?? (t['recording']?['title'] as String?) ?? '',
          artist: credit.isEmpty ? albumArtist : credit,
          lengthMs: (t['length'] ?? t['recording']?['length']) as int?,
        ));
      }
    }
    return MbReleaseDetail(rel, tracks, media.length);
  }

  static List<({String name, int votes})> _genres(dynamic j) => [
        for (final g in (j is Map ? j['genres'] as List? : null) ?? const [])
          if (g is Map && g['name'] is String) (name: g['name'] as String, votes: _int(g['count'])),
      ];

  /// The genres MusicBrainz users voted onto a release, and the release group (album) it belongs to.
  Future<(List<({String name, int votes})>, String)> releaseGenres(String releaseId) async {
    final j = await _get('release/$releaseId', {'inc': 'genres+release-groups'});
    final group = j is Map ? j['release-group'] : null;
    return (_genres(j), (group is Map ? group['id'] as String? : null) ?? '');
  }

  /// The genres voted onto a release group: the album across all its versions.
  Future<List<({String name, int votes})>> releaseGroupGenres(String groupId) async =>
      _genres(await _get('release-group/$groupId', {'inc': 'genres'}));

  /// Every genre on MusicBrainz's official list, one per line.
  Future<String> genreList() async {
    try {
      final text = await _get('genre/all', const {}, text: true) as String;
      if (text.contains('\n') && !text.trimLeft().startsWith('{') && !text.trimLeft().startsWith('<')) return text;
    } on MusicBrainzException {
      // Fall back to the list a page at a time.
    }
    final names = <String>[];
    for (var offset = 0;; offset += 100) {
      final j = await _get('genre/all', {'limit': '100', 'offset': '$offset'});
      final page = (j['genres'] as List?) ?? const [];
      names.addAll([for (final g in page) if (g['name'] is String) g['name'] as String]);
      if (page.length < 100 || offset + 100 >= _int(j['genre-count'])) break;
    }
    return names.join('\n');
  }

  /// Front cover from the Cover Art Archive (500 px), or null.
  /// With [group] true, [releaseId] is a release group (the album across all its versions).
  Future<Uint8List?> coverArt(String releaseId, {bool group = false}) async {
    try {
      return await _image('${group ? 'release-group' : 'release'}/$releaseId/front-500')
          .timeout(const Duration(seconds: 30));
    } catch (_) {
      return null;
    }
  }

  final _thumbs = <String, Future<Uint8List?>>{};

  /// A small front cover (250 px) for the results list, fetched once per
  /// release. Falls back to the album's (release group's) cover when this
  /// exact release has none. Null when there's no art or it won't load.
  Future<Uint8List?> thumbnail(MbRelease r) => _thumbs[r.id] ??= _thumbnail(r);

  Future<Uint8List?> _thumbnail(MbRelease r) async {
    Future<Uint8List?> get(String url) async {
      try {
        return await _image(url).timeout(const Duration(seconds: 20));
      } catch (_) {
        return null;
      }
    }

    return await get('release/${r.id}/front-250') ??
        (r.releaseGroupId.isEmpty ? null : await get('release-group/${r.releaseGroupId}/front-250'));
  }

  Future<Uint8List?> _image(String path) async {
    final req = await _http.getUrl(_coverBase.resolve(path));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close();
    if (res.statusCode != 200) {
      await res.drain<void>();
      return null;
    }
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
    }
    return b.takeBytes();
  }
}

// ---------------------------------------------------------------- matching

/// Orders album search results for [songCount] songs: the same number of
/// tracks first, then releases big enough to hold every song (fewest extra
/// tracks first, e.g. a deluxe edition), then smaller ones (closest first).
/// Ties keep MusicBrainz's own best-match order.
List<MbRelease> rankReleases(List<MbRelease> releases, int songCount) {
  int group(MbRelease r) => r.trackCount == songCount ? 0 : (r.trackCount > songCount ? 1 : 2);
  final indexed = [for (var i = 0; i < releases.length; i++) (i, releases[i])];
  indexed.sort((a, b) {
    final ga = group(a.$2), gb = group(b.$2);
    if (ga != gb) return ga.compareTo(gb);
    final da = (a.$2.trackCount - songCount).abs(), db = (b.$2.trackCount - songCount).abs();
    if (da != db) return da.compareTo(db);
    if (a.$2.score != b.$2.score) return b.$2.score.compareTo(a.$2.score);
    return a.$1.compareTo(b.$1);
  });
  return [for (final (_, r) in indexed) r];
}

String normTitle(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'^\s*\d{1,3}\s*[-._)]?\s+'), '') // leading track numbers
    .replaceAll(RegExp(r'\.(mp3|flac)$'), '')
    .replaceAll(RegExp(r'[’`]'), "'")
    .replaceAll(RegExp(r"[^a-z0-9' ]+"), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

double titleSimilarity(String a, String b) {
  final x = normTitle(a), y = normTitle(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  final ta = x.split(' ').toSet(), tb = y.split(' ').toSet();
  final inter = ta.intersection(tb).length;
  final union = ta.union(tb).length;
  return union == 0 ? 0 : inter / union;
}

/// For each local song, the index of the MusicBrainz track it matches (or null).
List<int?> matchTracks(List<Track> local, List<MbTrack> remote) {
  final pairs = <(double, int, int)>[];
  for (var i = 0; i < local.length; i++) {
    for (var j = 0; j < remote.length; j++) {
      final l = local[i], r = remote[j];
      var score = titleSimilarity(l.title, r.title) * 2;
      if (l.trackNo != null && l.trackNo == r.number && (l.discNo ?? 1) == r.disc) score += 1;
      if (l.durationMs > 0 && r.lengthMs != null) {
        final diff = (l.durationMs - r.lengthMs!).abs();
        score += (1 - diff / 8000).clamp(0.0, 1.0);
      }
      if (score >= 1.2) pairs.add((score, i, j));
    }
  }
  pairs.sort((a, b) => b.$1.compareTo(a.$1));
  final out = List<int?>.filled(local.length, null);
  final used = <int>{};
  for (final (_, i, j) in pairs) {
    if (out[i] != null || used.contains(j)) continue;
    out[i] = j;
    used.add(j);
  }
  return out;
}
