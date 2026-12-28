// Artist photos for the artist view.
//
// Photos come from Deezer's public search (https://developers.deezer.com/api/search),
// which needs no account or key. Only the artist's name is sent. Each photo is
// saved once in Lemon's support folder, so it's fetched a single time per artist.
// You can also pick your own photo for an artist, which is never replaced.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// What Lemon knows about one artist's photo.
class _Entry {
  _Entry({this.file, required this.checked, this.custom = false});
  final String? file; // file name in the photos folder, or null when none was found
  final int checked; // when we last looked (ms since epoch)
  final bool custom; // chosen by you: never looked up again

  Map<String, dynamic> toJson() => {if (file != null) 'file': file, 'checked': checked, if (custom) 'custom': true};
  static _Entry fromJson(Map<String, dynamic> j) =>
      _Entry(file: j['file'] as String?, checked: (j['checked'] as num?)?.toInt() ?? 0, custom: j['custom'] == true);
}

/// Lowercase, without "the", accents or punctuation: "The Beatles" and "beatles" match.
String normalizeArtist(String s) {
  var t = s.toLowerCase().trim();
  const accents = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'æ': 'ae',
    'ç': 'c',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ñ': 'n',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ß': 'ss',
    '&': 'and',
    '\$': 's',
  };
  t = t.split('').map((c) => accents[c] ?? c).join();
  if (t.startsWith('the ')) t = t.substring(4);
  return t.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
}

/// The names to try for an artist: the full name first, then the main artist of
/// "A feat. B", "A & B", "A, B", "A x B" and so on.
List<String> artistQueries(String name) {
  final out = <String>[name.trim()];
  final main = name
      .split(RegExp(r'\s+(feat\.?|ft\.?|featuring|with|vs\.?|x|&|and)\s+|\s*[,;/]\s*', caseSensitive: false))
      .first
      .trim();
  if (main.isNotEmpty && main != out.first) out.add(main);
  return out;
}

/// Artists that never get a photo.
bool isPhotoless(String artist) {
  final n = normalizeArtist(artist);
  return n.isEmpty || n == 'unknownartist' || n == 'variousartists' || n == 'various';
}

/// Picks the search result whose name matches [query], or null. Deezer lists
/// popular artists first, so a near-miss would often be the wrong person:
/// only an exact (normalized) match counts.
Map<String, dynamic>? pickDeezerArtist(String query, List<dynamic> results) {
  final want = normalizeArtist(query);
  for (final r in results) {
    if (r is Map<String, dynamic> && normalizeArtist('${r['name'] ?? ''}') == want) return r;
  }
  return null;
}

/// The photo address for a Deezer result at [size] pixels, or null when the
/// artist has no photo (Deezer then gives an address with an empty image id,
/// which is its grey silhouette).
String? deezerPictureUrl(Map<String, dynamic> artist, {int size = 640}) {
  for (final key in ['picture_xl', 'picture_big', 'picture_medium']) {
    final url = '${artist[key] ?? ''}';
    final m = RegExp(r'^(https://[^/]+/images/artist/)([0-9a-f]+)/').firstMatch(url);
    if (m != null) return '${m[1]}${m[2]}/${size}x$size-000000-80-0-0.jpg';
  }
  return null;
}

class ArtistPhotos extends ChangeNotifier {
  ArtistPhotos({HttpClient? client}) : _http = client ?? HttpClient();
  static final instance = ArtistPhotos();

  static const _ua = 'Lemon ( https://lemonmusic.app )';

  /// Look again for artists that had no photo after this long.
  static const retryAfter = Duration(days: 14);

  final HttpClient _http;
  Directory? _dir;
  final Map<String, _Entry> _index = {};
  final List<String> _queue = [];
  final Set<String> _queued = {};
  bool _working = false;
  Timer? _saveTimer;
  Future<void>? _opening;

  /// Off in Settings, or in screenshot mode: no lookups (saved photos still show).
  bool enabled = true;

  /// Bumped whenever a photo appears or changes, so pictures reload.
  int version = 0;

  Future<void> open({Directory? folder}) => _opening ??= _open(folder);

  Future<void> _open(Directory? folder) async {
    final dir = folder ?? Directory(p.join((await getApplicationSupportDirectory()).path, 'artist_photos'));
    await dir.create(recursive: true);
    try {
      final j = jsonDecode(await File(p.join(dir.path, 'index.json')).readAsString()) as Map<String, dynamic>;
      j.forEach((k, v) => _index[k] = _Entry.fromJson(v as Map<String, dynamic>));
    } catch (_) {}
    _dir = dir;
    notifyListeners();
    _pump();
  }

  String _key(String artist) => normalizeArtist(artist);

  /// A new name each time, so a replaced photo never shows the old cached picture.
  String _fileStem(String key) =>
      '${sha1.convert(utf8.encode(key)).toString().substring(0, 16)}-${DateTime.now().millisecondsSinceEpoch}';

  /// The saved photo for [artist], if there is one. Asks for it to be looked up
  /// when it hasn't been yet; listeners hear when it arrives.
  File? photoFor(String artist) {
    if (isPhotoless(artist)) return null;
    final dir = _dir;
    if (dir == null) {
      _request(artist);
      return null;
    }
    final e = _index[_key(artist)];
    if (e == null ||
        (e.file == null &&
            !e.custom &&
            DateTime.now().millisecondsSinceEpoch - e.checked > retryAfter.inMilliseconds)) {
      _request(artist);
    }
    return e?.file == null ? null : File(p.join(dir.path, e!.file!));
  }

  /// True when you chose this artist's photo yourself.
  bool isCustom(String artist) => _index[_key(artist)]?.custom ?? false;

  void _request(String artist) {
    if (!enabled) return;
    final k = _key(artist);
    if (_queued.add(k)) {
      _queue.add(artist);
      _pump();
    }
  }

  Future<void> _pump() async {
    if (_working || _dir == null || !enabled) return;
    _working = true;
    try {
      while (_queue.isNotEmpty && enabled) {
        final artist = _queue.removeAt(0);
        try {
          await _lookUp(artist);
        } catch (e) {
          // Offline or Deezer unhappy: try again next time Lemon opens.
          debugPrint('Artist photo for $artist: $e');
        }
        // Deezer allows 50 requests every 5 seconds; stay well under.
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    } finally {
      _working = false;
    }
  }

  Future<void> _lookUp(String artist) async {
    final k = _key(artist);
    if (_index[k]?.custom ?? false) return;
    String? url;
    for (final q in artistQueries(artist)) {
      final res = await _getJson(Uri.https('api.deezer.com', '/search/artist', {'q': q, 'limit': '10'}));
      final hit = pickDeezerArtist(q, (res['data'] as List?) ?? const []);
      if (hit != null) {
        url = deezerPictureUrl(hit);
        if (url != null) break;
      }
    }
    String? file;
    if (url != null) {
      final bytes = await _getBytes(Uri.parse(url));
      file = '${_fileStem(k)}.jpg';
      await File(p.join(_dir!.path, file)).writeAsBytes(bytes, flush: true);
    }
    if (_index[k]?.custom ?? false) return; // you picked one while we were looking
    _index[k] = _Entry(file: file, checked: DateTime.now().millisecondsSinceEpoch);
    _changed();
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) async {
    final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close().timeout(const Duration(seconds: 20));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw HttpException('Deezer answered ${res.statusCode}');
    final j = jsonDecode(body);
    if (j is Map<String, dynamic> && j['error'] != null) throw HttpException('Deezer: ${j['error']}');
    return j as Map<String, dynamic>;
  }

  Future<Uint8List> _getBytes(Uri uri) async {
    final req = await _http.getUrl(uri).timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.userAgentHeader, _ua);
    final res = await req.close().timeout(const Duration(seconds: 30));
    if (res.statusCode != 200) throw HttpException('Photo download answered ${res.statusCode}');
    final b = BytesBuilder(copy: false);
    await for (final chunk in res) {
      b.add(chunk);
    }
    return b.takeBytes();
  }

  /// Remembers the photo [artist] has now. Calling what it returns puts it back.
  Future<Future<void> Function()> keep(String artist) async {
    await open();
    final k = _key(artist);
    final was = _index[k];
    final old = was?.file == null ? null : File(p.join(_dir!.path, was!.file!));
    final bytes = old != null && await old.exists() ? await old.readAsBytes() : null;
    return () async {
      if (_index[k]?.file != was?.file) await _deleteFile(k);
      if (was == null || (was.file != null && bytes == null)) {
        // It hadn't been looked up yet (or its file was missing): look again.
        _index.remove(k);
        _queued.remove(k);
      } else {
        if (bytes != null) await old!.writeAsBytes(bytes, flush: true);
        _index[k] = was;
      }
      _changed();
    };
  }

  /// Uses the picture at [source] for [artist] from now on.
  Future<void> setCustom(String artist, String source) async {
    await open();
    final k = _key(artist);
    final file = '${_fileStem(k)}-own${p.extension(source).toLowerCase()}';
    await _deleteFile(k);
    await File(source).copy(p.join(_dir!.path, file));
    _index[k] = _Entry(file: file, checked: DateTime.now().millisecondsSinceEpoch, custom: true);
    _changed();
  }

  /// Forgets the photo (yours or Deezer's) and looks it up again.
  Future<void> findAgain(String artist) async {
    await open();
    final k = _key(artist);
    await _deleteFile(k);
    _index.remove(k);
    _queued.remove(k);
    _changed();
    _request(artist);
  }

  /// No photo for this artist, and don't look for one.
  Future<void> remove(String artist) async {
    await open();
    final k = _key(artist);
    await _deleteFile(k);
    _index[k] = _Entry(checked: DateTime.now().millisecondsSinceEpoch, custom: true);
    _changed();
  }

  Future<void> _deleteFile(String k) async {
    final f = _index[k]?.file;
    if (f == null) return;
    try {
      await File(p.join(_dir!.path, f)).delete();
    } catch (_) {}
  }

  void setEnabled(bool on) {
    if (on == enabled) return;
    enabled = on;
    if (on) {
      _queued.clear();
      notifyListeners(); // pictures on screen ask again
      _pump();
    } else {
      _queue.clear();
      _queued.clear();
    }
  }

  void _changed() {
    version++;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), () {
      final dir = _dir;
      if (dir == null) return;
      File(p.join(dir.path, 'index.json'))
          .writeAsString(jsonEncode({for (final e in _index.entries) e.key: e.value.toJson()}))
          .catchError((_) => File(''));
    });
  }
}
