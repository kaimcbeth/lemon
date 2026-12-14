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
  });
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

class MusicBrainz {
  MusicBrainz({HttpClient? client}) : _http = client ?? HttpClient();
  final HttpClient _http;
  DateTime _last = DateTime(0);

  Future<dynamic> _get(String path, Map<String, String> query) async {
    // Be polite: at most one request per second.
    final wait = const Duration(milliseconds: 1100) - DateTime.now().difference(_last);
    if (!wait.isNegative) await Future<void>.delayed(wait);
    _last = DateTime.now();
    final uri = Uri.https('musicbrainz.org', '/ws/2/$path', {...query, 'fmt': 'json'});
    final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    req.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode == 503) throw Exception('MusicBrainz is busy right now. Try again in a moment.');
    if (res.statusCode != 200) throw Exception('MusicBrainz said ${res.statusCode}.');
    return jsonDecode(body);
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

  /// Front cover from the Cover Art Archive (500 px), or null.
  Future<Uint8List?> coverArt(String releaseId) async {
    try {
      final req = await _http
          .getUrl(Uri.parse('https://coverartarchive.org/release/$releaseId/front-500'))
          .timeout(const Duration(seconds: 15));
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) return null;
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        b.add(chunk);
      }
      return b.takeBytes();
    } catch (_) {
      return null;
    }
  }
}

// ---------------------------------------------------------------- matching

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
