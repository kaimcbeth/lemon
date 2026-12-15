// Album covers for Soulseek search results.
//
// Soulseek sends no pictures with search results, so Lemon guesses the artist
// and album from the folder name (e.g. "Sonic Youth - Confusion Is Sex (1983)
// [CD FLAC]") and looks the album up on Deezer's public search, the same
// service the artist photos use. Only the guessed artist and album are sent.
// A cover is only used when the album title matches and the artist matches
// the folder path or what you searched for, so a wrong guess shows the plain
// disc instead of someone else's cover.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../artist_photos.dart';

/// Artist (when it can tell) and album guessed from a result's folder path.
typedef ReleaseGuess = ({String? artist, String album});

// Folder names that say nothing about the album.
final _genericFolder = RegExp(
    r'^(@@.*|music|musique|musik|mp3s?|flacs?|audio|albums?|eps?|singles?|downloads?|complete|soulseek|share[sd]?|'
    r'library|itunes|itunes media|media|[a-z]:|users?|home|cd ?\d+|dis[ck] ?\d+|various( artists)?|va|'
    r'new|incoming|unsorted|misc|other|lossless|hi-?res|\d{4}s?)$',
    caseSensitive: false);

/// Removes bracketed extras, years and format notes from a folder name:
/// "Confusion Is Sex (1983) [1987, US, SST CD 096] [CD FLAC]" → "Confusion Is Sex".
String cleanReleaseName(String s) {
  var t = s.replaceAll('_', ' ');
  t = t.replaceAll(RegExp(r'\[[^\]]*\]|\{[^}]*\}'), ' ');
  // Parentheses holding a year or a format, not ones that are part of the title.
  t = t.replaceAll(
      RegExp(
          r'\((?:[^)]*\b(?:19|20)\d{2}\b[^)]*|[^)]*\b(?:flac|mp3|320|v0|web|cd|vinyl|lossless|24.?bit|kbps)\b[^)]*)\)',
          caseSensitive: false),
      ' ');
  // "2025 - Title" and "Title - 2015".
  t = t.replaceAll(RegExp(r'^\s*(?:19|20)\d{2}\s*[-–.]\s*'), '');
  t = t.replaceAll(RegExp(r'\s*[-–]\s*(?:19|20)\d{2}\s*$'), '');
  t = t.replaceAll(RegExp(r'\b(?:flac|mp3|320|v0|web|16-?44|24-?\d+)\b', caseSensitive: false), ' ');
  return t.replaceAll(RegExp(r'\s+'), ' ').replaceAll(RegExp(r'^[\s\-–.]+|[\s\-–.]+$'), '').trim();
}

/// Guesses the release from a backslash-separated Soulseek folder path, or
/// null when there isn't a usable album name.
ReleaseGuess? guessRelease(String folder) {
  final parts = folder.split('\\').where((s) => s.trim().isNotEmpty).toList();
  if (parts.isEmpty) return null;
  // "Album\CD1": the album is the parent.
  var i = parts.length - 1;
  if (i > 0 && RegExp(r'^(cd|dis[ck])\s*\d+$', caseSensitive: false).hasMatch(parts[i].trim())) i--;
  final raw = parts[i];
  String? artist;
  var album = raw;
  // "Artist - Album" in one folder name (but not "2025 - Album").
  final dash = RegExp(r'^\s*(.+?)\s+[-–]\s+(.+)$').firstMatch(raw);
  final year = RegExp(r'^\s*(19|20)\d{2}\b');
  if (dash != null && !year.hasMatch(dash[1]!) && cleanReleaseName(dash[2]!).isNotEmpty && !year.hasMatch(dash[2]!)) {
    artist = cleanReleaseName(dash[1]!);
    album = dash[2]!;
  } else if (i > 0 && !_genericFolder.hasMatch(parts[i - 1].trim())) {
    artist = cleanReleaseName(parts[i - 1]);
  }
  album = cleanReleaseName(album);
  if (album.isEmpty || _genericFolder.hasMatch(album)) return null;
  if (artist != null && (artist.isEmpty || _genericFolder.hasMatch(artist))) artist = null;
  return (artist: artist, album: album);
}

/// Title without "(Deluxe Edition)", "[Remastered]" and the like, normalized.
String _title(String s) => normalizeArtist(s.replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), ''));

/// Picks the Deezer album that matches [guess]: same title, and an artist that
/// matches the guessed one, or that appears in [context] (the folder path and
/// what was searched for) when the folder didn't name one.
Map<String, dynamic>? pickDeezerAlbum(ReleaseGuess guess, String context, List<dynamic> results) {
  final want = _title(guess.album);
  if (want.isEmpty) return null;
  final ctx = normalizeArtist(context);
  final wantArtist = guess.artist == null ? null : normalizeArtist(guess.artist!);
  for (final r in results) {
    if (r is! Map<String, dynamic>) continue;
    if (_title('${r['title'] ?? ''}') != want) continue;
    final a = r['artist'];
    final name = normalizeArtist(a is Map ? '${a['name'] ?? ''}' : '');
    if (name.isEmpty) continue;
    final ok = wantArtist != null ? (name == wantArtist || ctx.contains(name)) : ctx.contains(name);
    if (ok && '${r['cover_medium'] ?? ''}'.startsWith('https://')) return r;
  }
  return null;
}

class SearchCovers extends ChangeNotifier {
  SearchCovers({HttpClient? client}) : _http = client ?? HttpClient();
  static final instance = SearchCovers();

  static const _ua = 'Lemon ( https://lemonmusic.app )';

  final HttpClient _http;

  // Lookup key → cover address ('' when none was found). Kept for this session.
  final Map<String, String> _found = {};
  final List<(String, ReleaseGuess, String)> _queue = [];
  final Set<String> _queued = {};
  bool _working = false;

  /// Follows the "find pictures online" setting (shared with artist photos).
  bool get enabled => ArtistPhotos.instance.enabled;

  static String _key(ReleaseGuess g) => '${normalizeArtist(g.artist ?? '')}|${_title(g.album)}';

  /// The cover address for a result folder, or null. Looks it up when it
  /// hasn't been yet; listeners hear when it arrives. [context] is what you
  /// searched for.
  String? coverFor(String folder, String context) {
    final g = guessRelease(folder);
    if (g == null) return null;
    final k = _key(g);
    final hit = _found[k];
    if (hit != null) return hit.isEmpty ? null : hit;
    if (enabled && _queued.add(k)) {
      _queue.add((k, g, '$folder $context'));
      _pump();
    }
    return null;
  }

  /// A new search: drop lookups for rows nobody is looking at any more.
  void clearQueue() {
    for (final (k, _, _) in _queue) {
      _queued.remove(k);
    }
    _queue.clear();
  }

  Future<void> _pump() async {
    if (_working) return;
    _working = true;
    try {
      while (_queue.isNotEmpty && enabled) {
        // Newest first: the rows on screen now.
        final (k, g, ctx) = _queue.removeLast();
        try {
          _found[k] = await _lookUp(g, ctx) ?? '';
          notifyListeners();
        } catch (e) {
          debugPrint('Soulseek cover for ${g.album}: $e');
          _queued.remove(k); // offline: try again when the row is shown again
        }
        // Deezer allows 50 requests every 5 seconds; stay well under.
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      _working = false;
    }
  }

  Future<String?> _lookUp(ReleaseGuess g, String context) async {
    final q = g.artist == null ? g.album : '${g.artist} ${g.album}';
    final req = await _http
        .getUrl(Uri.https('api.deezer.com', '/search/album', {'q': q, 'limit': '15'}))
        .timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw HttpException('Deezer answered ${res.statusCode}');
    final j = jsonDecode(body);
    if (j is! Map<String, dynamic> || j['error'] != null) throw HttpException('Deezer: ${j is Map ? j['error'] : j}');
    final hit = pickDeezerAlbum(g, context, (j['data'] as List?) ?? const []);
    return hit == null ? null : '${hit['cover_medium']}';
  }
}
