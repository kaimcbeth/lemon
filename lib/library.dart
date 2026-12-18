import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import 'id3.dart';
import 'playlists.dart';

import 'tags.dart';

/// What the system calls the place deleted files go: "the Trash" or "the Recycle Bin".
String get trashName => Platform.isWindows ? 'Recycle Bin' : 'Trash';

class Track {
  Track({
    required this.id,
    required this.path,
    this.title = '',
    this.artist = '',
    this.album = '',
    this.albumArtist = '',
    this.genre = '',
    this.trackNo,
    this.discNo,
    this.year = '',
    this.durationMs = 0,
    this.bitrate = 0,
    this.rating,
    this.playCount = 0,
    this.lastPlayed,
    this.dateAdded = 0,
    this.mbAlbumId = '',
  });

  factory Track.fromRow(Row r) => Track(
        id: r['id'] as int,
        path: r['path'] as String,
        title: (r['title'] as String?) ?? '',
        artist: (r['artist'] as String?) ?? '',
        album: (r['album'] as String?) ?? '',
        albumArtist: (r['album_artist'] as String?) ?? '',
        genre: (r['genre'] as String?) ?? '',
        trackNo: r['track_no'] as int?,
        discNo: r['disc_no'] as int?,
        year: (r['year'] as String?) ?? '',
        durationMs: (r['duration_ms'] as int?) ?? 0,
        bitrate: (r['bitrate'] as int?) ?? 0,
        rating: (r['rating'] as num?)?.toDouble(),
        playCount: (r['play_count'] as int?) ?? 0,
        lastPlayed: r['last_played'] as int?,
        dateAdded: (r['date_added'] as int?) ?? 0,
        mbAlbumId: (r['mb_album_id'] as String?) ?? '',
      );

  final int id;
  final String path;
  final String title, artist, album, albumArtist, genre, year;
  final int? trackNo, discNo;
  final int durationMs, bitrate, dateAdded;

  /// The MusicBrainz release this song was matched to ('' if never matched).
  final String mbAlbumId;
  double? rating;
  int playCount;
  int? lastPlayed;

  String get browseArtist {
    final a = albumArtist.isNotEmpty ? albumArtist : artist;
    return a.isEmpty ? 'Unknown Artist' : a;
  }

  String get browseAlbum => album.isEmpty ? 'Unknown Album' : album;
  String get browseGenre => genre.isEmpty ? 'Unknown Genre' : genre;

  late final String searchText = '$title $artist $album $albumArtist $genre'.toLowerCase();
}

enum SortKey { track, title, artist, album, genre, time, rating, plays, added, albumAverage, path }

/// How many "ghost" songs at your library-wide average each album's score is padded with (see [bayesianScore]).
/// The bigger it is, the more a short album or EP has to prove before it ranks with long albums.
const kDefaultScoreWeight = 5;
const kMaxScoreWeight = 15;

/// What every score is pulled toward: the average of every rated song in the library, and how hard
/// (the number of ghost songs, [weight]).
class RatingPrior {
  const RatingPrior(this.mean, this.weight);

  /// Builds the prior from the whole library. With nothing rated there's nothing to pull toward.
  factory RatingPrior.of(Iterable<Track> library, {int weight = kDefaultScoreWeight}) {
    var n = 0;
    var sum = 0.0;
    for (final t in library) {
      if (t.rating != null) {
        n++;
        sum += t.rating!;
      }
    }
    return RatingPrior(n == 0 ? 0 : sum / n, n == 0 ? 0 : weight);
  }

  /// No pull at all: scores are plain averages.
  static const none = RatingPrior(0, 0);

  final double mean;
  final int weight;
}

/// The Bayesian average of [count] ratings adding up to [sum]: the album's own average, blended with
/// [RatingPrior.weight] ghost songs rated at the library average. A 4-song EP averaging 9 moves a lot toward
/// your average; a 12-song album averaging 9 barely moves. Null when nothing is rated.
double? bayesianScore(double sum, int count, RatingPrior prior) =>
    count == 0 ? null : (sum + prior.weight * prior.mean) / (count + prior.weight);

/// Identifies an album: its artist and name.
String albumKeyOf(Track t) => '${t.browseArtist}\u0000${t.browseAlbum}';

/// Whether the songs shown are one album that's been matched with MusicBrainz,
/// for the line under the song list. Null when they aren't a single album.
({bool all, int matched, int total})? musicBrainzMatch(List<Track> songs) {
  if (songs.isEmpty) return null;
  final key = albumKeyOf(songs.first);
  if (songs.first.album.isEmpty || songs.any((t) => albumKeyOf(t) != key)) return null;
  final matched = songs.where((t) => t.mbAlbumId.isNotEmpty).length;
  return (all: matched == songs.length, matched: matched, total: songs.length);
}

/// The score of each album in [tracks] that has more than half its songs rated (see [bayesianScore]).
Map<String, double> albumScores(Iterable<Track> tracks, RatingPrior prior) {
  final count = <String, int>{}, rated = <String, int>{}, sum = <String, double>{};
  for (final t in tracks) {
    final k = albumKeyOf(t);
    count[k] = (count[k] ?? 0) + 1;
    if (t.rating == null) continue;
    rated[k] = (rated[k] ?? 0) + 1;
    sum[k] = (sum[k] ?? 0) + t.rating!;
  }
  return {
    for (final e in rated.entries)
      if (hasEnoughRatedForScore(e.value, count[e.key]!)) e.key: bayesianScore(sum[e.key]!, e.value, prior)!,
  };
}

/// An album only gets a score once most of its songs are rated: more than half.
bool hasEnoughRatedForScore(int rated, int songs) => rated > 0 && rated * 2 > songs;

/// How many of an album's [songs] must be rated before its score shows.
int ratedNeededForScore(int songs) => songs ~/ 2 + 1;

/// The share of the library rated (percent) at which Lemon celebrates.
const kLibraryMilestones = [10, 25, 50, 75, 90, 100];

/// The highest milestone (percent) passed on the way from [before] to [after] rated songs out of [total],
/// or null when none was. Going down never counts.
int? libraryMilestoneCrossed(int before, int after, int total) {
  if (total <= 0 || after <= before) return null;
  int? hit;
  for (final m in kLibraryMilestones) {
    // Compare whole numbers: rated * 100 >= m * total means at least m percent.
    if (before * 100 < m * total && after * 100 >= m * total) hit = m;
  }
  return hit;
}

int _cmpStr(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

int _albumOrder(Track a, Track b) {
  var c = _cmpStr(a.album, b.album);
  if (c != 0) return c;
  c = (a.discNo ?? 0).compareTo(b.discNo ?? 0);
  if (c != 0) return c;
  c = (a.trackNo ?? 0).compareTo(b.trackNo ?? 0);
  if (c != 0) return c;
  return _cmpStr(a.title, b.title);
}

int _baseOrder(Track a, Track b) {
  final c = _cmpStr(a.browseArtist, b.browseArtist);
  return c != 0 ? c : _albumOrder(a, b);
}

/// [albumAverage] is needed to sort by album score (see [albumScores]).
List<Track> sortTracks(List<Track> list, SortKey? key, bool ascending, {Map<String, double>? albumAverage}) {
  if (key == null) return List.of(list);
  int cmp(Track a, Track b) {
    var c = switch (key) {
      SortKey.track => (a.trackNo ?? 0).compareTo(b.trackNo ?? 0),
      SortKey.title => _cmpStr(a.title, b.title),
      SortKey.artist => _cmpStr(a.browseArtist, b.browseArtist),
      SortKey.album => _albumOrder(a, b),
      SortKey.genre => _cmpStr(a.genre, b.genre),
      SortKey.time => a.durationMs.compareTo(b.durationMs),
      SortKey.rating => (a.rating ?? -1).compareTo(b.rating ?? -1),
      SortKey.plays => a.playCount.compareTo(b.playCount),
      SortKey.added => a.dateAdded.compareTo(b.dateAdded),
      SortKey.path => _cmpStr(a.path, b.path),
      SortKey.albumAverage =>
        (albumAverage?[albumKeyOf(a)] ?? -1).compareTo(albumAverage?[albumKeyOf(b)] ?? -1),
    };
    if (!ascending) c = -c;
    return c != 0 ? c : _baseOrder(a, b);
  }

  return List.of(list)..sort(cmp);
}

// ---- background work (top-level so isolates capture nothing else) ----

Map<String, List<int>> _listMp3Files(String folder) {
  final out = <String, List<int>>{};
  void walk(Directory d) {
    List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        walk(e);
      } else if (e is File && kLibraryExtensions.contains(p.extension(name).replaceFirst('.', '').toLowerCase())) {
        try {
          final st = e.statSync();
          out[e.path] = [st.modified.millisecondsSinceEpoch, st.size];
        } catch (_) {}
      }
    }
  }

  walk(Directory(folder));
  return out;
}

Future<Map<String, List<int>>> _listInBackground(String folder) => Isolate.run(() => _listMp3Files(folder));

/// What happened to a batch of dropped files and folders.
class ImportResult {
  ImportResult(this.paths, this.copied, this.skipped);

  /// Where the songs now live (all inside the music folder).
  final List<String> paths;

  /// How many were copied in (the rest were already in the music folder).
  final int copied;

  /// Files that were not music Lemon can play.
  final int skipped;
}

bool _isMusic(String path) => kLibraryExtensions.contains(p.extension(path).replaceFirst('.', '').toLowerCase());

/// A free name next to [path]: "Song.mp3", then "Song 2.mp3", "Song 3.mp3"...
String _freeName(String path) {
  if (!File(path).existsSync()) return path;
  final dir = p.dirname(path), base = p.basenameWithoutExtension(path), ext = p.extension(path);
  for (var n = 2;; n++) {
    final c = p.join(dir, '$base $n$ext');
    if (!File(c).existsSync()) return c;
  }
}

/// Copies dropped files and folders into [musicFolder]. A dropped folder keeps
/// its name and layout; loose files go into "Imported". Anything already in the
/// music folder stays where it is. Runs in a background isolate.
@visibleForTesting
List<Object> importPathsSync(List<String> dropped, String musicFolder) {
  final out = <String>[];
  var copied = 0, skipped = 0;

  void take(File src, String dest) {
    if (!_isMusic(src.path)) {
      skipped++;
      return;
    }
    if (p.isWithin(musicFolder, src.path) || p.equals(musicFolder, src.path)) {
      out.add(src.path);
      return;
    }
    try {
      final existing = File(dest);
      if (existing.existsSync() && existing.lengthSync() == src.lengthSync()) {
        out.add(dest); // already copied earlier
        return;
      }
      final target = _freeName(dest);
      Directory(p.dirname(target)).createSync(recursive: true);
      src.copySync(target);
      out.add(target);
      copied++;
    } catch (_) {
      skipped++;
    }
  }

  void walk(Directory d, String destDir) {
    List<FileSystemEntity> entries;
    try {
      entries = d.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        walk(e, p.join(destDir, name));
      } else if (e is File) {
        take(e, p.join(destDir, name));
      }
    }
  }

  for (final path in dropped) {
    if (FileSystemEntity.isDirectorySync(path)) {
      walk(Directory(path), p.join(musicFolder, p.basename(path)));
    } else if (FileSystemEntity.isFileSync(path)) {
      take(File(path), p.join(musicFolder, 'Imported', p.basename(path)));
    }
  }
  return [out, copied, skipped];
}

Future<List<Map<String, Object?>>> _readInBackground(List<String> paths) =>
    Isolate.run(() => paths.map(readTrackInfo).whereType<Map<String, Object?>>().toList());

Future<bool> _writeRatingInBackground(String path, double? rating) =>
    Isolate.run(() => writeRatingAny(path, rating));

Future<Uint8List?> loadArtwork(String path) => Isolate.run(() => readArtwork(path));

/// Recently loaded cover art, so scrolling back through the album grid
/// doesn't read the same files again. A null entry means "this file has no art".
class ArtworkCache {
  static const _max = 400;
  static final _bytes = <String, Uint8List?>{};
  static final _pending = <String, Future<Uint8List?>>{};

  static bool has(String path) => _bytes.containsKey(path);
  static Uint8List? peek(String path) => _bytes[path];

  static Future<Uint8List?> load(String path) {
    if (_bytes.containsKey(path)) return Future.value(_bytes[path]);
    return _pending[path] ??= loadArtwork(path).then<Uint8List?>((b) => b, onError: (_) => null).then((b) {
      _pending.remove(path);
      _bytes[path] = b;
      if (_bytes.length > _max) _bytes.remove(_bytes.keys.first);
      return b;
    });
  }

  /// Forget a file's art, after its tags (and maybe its cover) were rewritten.
  static void evict(String path) => _bytes.remove(path);
}

/// The music library: an index (SQLite) of the MP3s in the music folder.
/// The files themselves are the source of truth for ratings.
class LibraryStore extends ChangeNotifier {
  late final Database _db;
  final List<Track> tracks = [];
  String? musicFolder;
  bool scanning = false;
  bool importing = false;
  int scanDone = 0, scanTotal = 0;
  String? lastError;

  /// Albums added after this time (milliseconds) count as new until played. It starts at the moment this
  /// feature first runs, and moves on after a first import, so the music already there isn't all "new".
  int newSince = 0;

  /// Set when the music folder changes: that scan's songs aren't new either.
  bool _freshFolder = false;

  Future<void> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    _db = sqlite3.open(p.join(dir.path, 'lemon.db'));
    _db.execute('''
      CREATE TABLE IF NOT EXISTS tracks(
        id INTEGER PRIMARY KEY,
        path TEXT NOT NULL UNIQUE,
        title TEXT, artist TEXT, album TEXT, album_artist TEXT, genre TEXT,
        track_no INTEGER, disc_no INTEGER, year TEXT,
        duration_ms INTEGER, bitrate INTEGER, rating REAL,
        play_count INTEGER NOT NULL DEFAULT 0, last_played INTEGER,
        date_added INTEGER, mtime INTEGER, size INTEGER
      )''');
    _db.execute('CREATE TABLE IF NOT EXISTS settings(key TEXT PRIMARY KEY, value TEXT)');
    final cols = _db.select('PRAGMA table_info(tracks)').map((r) => r['name'] as String).toSet();
    if (!cols.contains('mb_album_id')) {
      _db.execute('ALTER TABLE tracks ADD COLUMN mb_album_id TEXT');
      // Read every file's tags once more on the next scan, to pick up matches
      // already in them (from Lemon or from other taggers like Picard).
      _db.execute('UPDATE tracks SET mtime = NULL');
    }
    _db.execute('CREATE TABLE IF NOT EXISTS playlists(id INTEGER PRIMARY KEY, name TEXT NOT NULL, rules TEXT)');
    _db.execute('CREATE TABLE IF NOT EXISTS playlist_tracks(playlist_id INTEGER NOT NULL, track_id INTEGER NOT NULL, '
        'position INTEGER NOT NULL)');
    musicFolder = getSetting('music_folder');
    final since = int.tryParse(getSetting('new_since') ?? '');
    if (since == null) {
      _setNewSince(DateTime.now().millisecondsSinceEpoch);
    } else {
      newSince = since;
    }
    _load();
    _loadPlaylists();
  }

  String? getSetting(String key) {
    final r = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  void setSetting(String key, String value) =>
      _db.execute('INSERT INTO settings(key, value) VALUES(?, ?) '
          'ON CONFLICT(key) DO UPDATE SET value = excluded.value', [key, value]);

  /// How many ghost songs pad each album's score (Settings > Ratings). 0 means plain averages.
  int get scoreWeight =>
      (int.tryParse(getSetting('score_weight') ?? '') ?? kDefaultScoreWeight).clamp(0, kMaxScoreWeight);

  set scoreWeight(int v) {
    setSetting('score_weight', '${v.clamp(0, kMaxScoreWeight)}');
    notifyListeners();
  }

  /// What album and artist scores are pulled toward: the average of every rated song.
  RatingPrior get ratingPrior => RatingPrior.of(tracks, weight: scoreWeight);

  void _setNewSince(int ms) {
    newSince = ms;
    setSetting('new_since', '$ms');
  }

  void _load() {
    tracks
      ..clear()
      ..addAll(_db.select('SELECT * FROM tracks').map(Track.fromRow));
  }

  // ------------------------------------------------------------ playlists

  final List<Playlist> playlists = [];

  void _loadPlaylists() {
    playlists.clear();
    for (final r in _db.select('SELECT id, name, rules FROM playlists ORDER BY name COLLATE NOCASE')) {
      final rules = r['rules'] as String?;
      final pl = Playlist(r['id'] as int, r['name'] as String, smart: rules == null ? null : SmartRules.decode(rules));
      if (!pl.isSmart) {
        pl.trackIds.addAll(_db
            .select('SELECT track_id FROM playlist_tracks WHERE playlist_id = ? ORDER BY position', [pl.id])
            .map((x) => x['track_id'] as int));
      }
      playlists.add(pl);
    }
  }

  Playlist createPlaylist(String name, {SmartRules? smart, List<Track> tracks = const []}) {
    _db.execute('INSERT INTO playlists(name, rules) VALUES(?, ?)', [name, smart?.encode()]);
    final id = _db.lastInsertRowId;
    _loadPlaylists();
    final pl = playlists.firstWhere((p) => p.id == id);
    if (tracks.isNotEmpty) addToPlaylist(pl, tracks);
    notifyListeners();
    return pl;
  }

  void renamePlaylist(Playlist pl, String name) {
    _db.execute('UPDATE playlists SET name = ? WHERE id = ?', [name, pl.id]);
    _loadPlaylists();
    notifyListeners();
  }

  void updateRules(Playlist pl, SmartRules rules) {
    _db.execute('UPDATE playlists SET rules = ? WHERE id = ?', [rules.encode(), pl.id]);
    _loadPlaylists();
    notifyListeners();
  }

  void deletePlaylist(Playlist pl) {
    _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?', [pl.id]);
    _db.execute('DELETE FROM playlists WHERE id = ?', [pl.id]);
    _loadPlaylists();
    notifyListeners();
  }

  /// Adds [add] to the end of [pl], skipping songs already in it. Returns how many were added.
  int addToPlaylist(Playlist pl, List<Track> add) {
    if (pl.isSmart) return 0;
    var pos = pl.trackIds.length;
    final before = pos;
    _db.execute('BEGIN');
    for (final t in add) {
      if (pl.trackIds.contains(t.id)) continue;
      _db.execute('INSERT INTO playlist_tracks(playlist_id, track_id, position) VALUES(?, ?, ?)', [pl.id, t.id, pos++]);
      pl.trackIds.add(t.id);
    }
    _db.execute('COMMIT');
    notifyListeners();
    return pos - before;
  }

  void removeFromPlaylist(Playlist pl, List<Track> remove) {
    final ids = remove.map((t) => t.id).toSet();
    pl.trackIds.removeWhere(ids.contains);
    _db.execute('BEGIN');
    _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?', [pl.id]);
    for (var i = 0; i < pl.trackIds.length; i++) {
      _db.execute('INSERT INTO playlist_tracks(playlist_id, track_id, position) VALUES(?, ?, ?)', [pl.id, pl.trackIds[i], i]);
    }
    _db.execute('COMMIT');
    notifyListeners();
  }

  /// Moves songs' files to the Trash (the Recycle Bin on Windows; deleted for
  /// good on Android) and forgets them.
  /// A folder left with no music in it (only cover art and the like) goes too.
  /// Returns how many files could not be removed.
  Future<int> trashTracks(List<Track> list) async {
    var failed = 0;
    final folders = <String>{};
    for (final t in list) {
      try {
        if (await File(t.path).exists()) await _removeFromDisk(t.path);
        _db.execute('DELETE FROM tracks WHERE id = ?', [t.id]);
        _db.execute('DELETE FROM playlist_tracks WHERE track_id = ?', [t.id]);
        folders.add(p.dirname(t.path));
      } catch (e) {
        debugPrint('Could not remove ${t.path}: $e');
        failed++;
      }
    }
    for (final dir in folders) {
      try {
        if (leftoverFolder(dir, musicFolder)) await _removeFromDisk(dir);
      } catch (e) {
        debugPrint('Could not remove folder $dir: $e');
      }
    }
    _load();
    _loadPlaylists();
    notifyListeners();
    return failed;
  }

  /// Where screenshot mode pretends the music lives.
  static String get demoMusicFolder => Platform.isWindows ? r'C:\Users\you\Music\Lemon' : '/Users/you/Music/Lemon';

  static Future<void> _removeFromDisk(String path) async {
    if (Platform.isWindows) {
      // The Recycle Bin, through the same call File Explorer's Delete uses.
      // The path goes in as an environment variable so no quoting can break it.
      final r = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-Command', _recycleScript],
        environment: {'LEMON_TRASH': path},
      );
      if (r.exitCode == 0) return;
      throw Exception(r.stderr);
    }
    if (Platform.isMacOS) {
      // Ask macOS itself for a Trash move (with Put Back), without going through
      // Finder, which needs an extra permission and can be slow to answer.
      final r = await Process.run('osascript', ['-l', 'JavaScript', '-e', _trashScript, path]);
      if (r.exitCode == 0) return;
      throw Exception(r.stderr);
    }
    final type = FileSystemEntity.typeSync(path, followLinks: false);
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
  }

  static const _recycleScript = r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName Microsoft.VisualBasic
$p = $env:LEMON_TRASH
if (Test-Path -LiteralPath $p -PathType Container) {
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
} else {
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($p, 'OnlyErrorDialogs', 'SendToRecycleBin')
}''';

  static const _trashScript = r"""
function run(argv) {
  ObjC.import('Foundation');
  const err = Ref();
  const ok = $.NSFileManager.defaultManager.trashItemAtURLResultingItemURLError($.NSURL.fileURLWithPath(argv[0]), null, err);
  if (!ok) throw new Error(err[0] ? ObjC.unwrap(err[0].localizedDescription) : 'Could not move to the Trash');
  return 'ok';
}""";

  /// Files that don't count as "something left in the folder" once the music is gone.
  static const _leftoverExtensions = {
    '.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.nfo', '.txt', '.log', '.cue', '.m3u', '.m3u8', '.sfv',
    '.md5', '.accurip', '.ini', '.db',
  };

  /// True when [dir] (inside [musicFolder], never the music folder itself) has
  /// no subfolders and nothing but cover art, rip logs and system clutter.
  static bool leftoverFolder(String dir, String? musicFolder) {
    if (musicFolder == null || musicFolder.isEmpty) return false;
    if (!p.isWithin(musicFolder, dir)) return false;
    final d = Directory(dir);
    if (!d.existsSync()) return false;
    for (final e in d.listSync(followLinks: false)) {
      if (e is! File) return false;
      final name = p.basename(e.path).toLowerCase();
      if (name == '.ds_store' || name == 'thumbs.db' || name == 'desktop.ini' || name == '.nomedia' || name.startsWith('._')) {
        continue;
      }
      if (!_leftoverExtensions.contains(p.extension(name))) return false;
    }
    return true;
  }

  List<Track> tracksFor(Playlist pl) {
    if (pl.isSmart) return pl.smart!.apply(tracks);
    final byId = {for (final t in tracks) t.id: t};
    return [for (final id in pl.trackIds) if (byId[id] != null) byId[id]!];
  }

  /// Shows sample songs without touching the index (for screenshots).
  void loadDemo(List<Track> demo) {
    tracks
      ..clear()
      ..addAll(demo);
    musicFolder = demoMusicFolder;
    notifyListeners();
  }

  Future<void> setMusicFolder(String folder) async {
    final old = musicFolder;
    if (old != null && old.isNotEmpty && !p.equals(old, folder)) await _followMovedSongs(old, folder);
    musicFolder = folder;
    setSetting('music_folder', folder);
    _freshFolder = true;
    notifyListeners();
    await scan();
  }

  /// When the music folder moves (say, copied onto a NAS), points each song at
  /// its copy in the new folder, so play counts, last played and playlist
  /// places come along instead of starting again.
  Future<void> _followMovedSongs(String oldFolder, String newFolder) async {
    final moves = <String, String>{};
    for (final r in _db.select('SELECT path FROM tracks')) {
      final path = r['path'] as String;
      if (p.isWithin(oldFolder, path)) moves[path] = p.join(newFolder, p.relative(path, from: oldFolder));
    }
    if (moves.isEmpty) return;
    final found = await Isolate.run(() => {
          for (final e in moves.entries)
            if (File(e.value).existsSync()) e.key: e.value,
        });
    if (found.isEmpty) return;
    _db.execute('BEGIN');
    final stmt = _db.prepare('UPDATE OR IGNORE tracks SET path = ? WHERE path = ?');
    found.forEach((from, to) => stmt.execute([to, from]));
    stmt.dispose();
    _db.execute('COMMIT');
    _load();
  }

  /// Finds new, changed and removed MP3s in the music folder.
  Future<void> scan() async {
    final folder = musicFolder;
    if (folder == null || scanning) return;
    scanning = true;
    scanDone = 0;
    scanTotal = 0;
    lastError = null;
    notifyListeners();
    try {
      // A music folder on a NAS vanishes when the NAS is off or the Mac is away
      // from home. Scanning then would find nothing and forget every song, with
      // its play count and playlist places, so wait until it is back instead.
      if (!await Directory(folder).exists()) {
        lastError = "Can't reach the music folder. If it's on your NAS, connect to it in Finder, then press Rescan.";
        return;
      }
      final found = await _listInBackground(folder);
      final existing = <String, Row>{
        for (final r in _db.select('SELECT path, mtime, size FROM tracks')) r['path'] as String: r,
      };
      if (found.isEmpty && existing.isNotEmpty) {
        lastError = 'No songs found in the music folder, so the library was left as it was. '
            "If it's on your NAS, check it's connected, then press Rescan.";
        return;
      }
      final toRead = <String>[];
      found.forEach((path, st) {
        final e = existing[path];
        if (e == null || e['mtime'] != st[0] || e['size'] != st[1]) toRead.add(path);
      });
      final firstImport = existing.isEmpty || _freshFolder;
      _freshFolder = false;
      final removed = existing.keys.where((k) => !found.containsKey(k)).toList();
      if (removed.isNotEmpty) {
        _db.execute('BEGIN');
        final del = _db.prepare('DELETE FROM tracks WHERE path = ?');
        for (final r in removed) {
          del.execute([r]);
        }
        del.dispose();
        _db.execute('COMMIT');
      }
      scanTotal = toRead.length;
      notifyListeners();
      const batch = 50;
      for (var i = 0; i < toRead.length; i += batch) {
        final chunk = toRead.sublist(i, math.min(i + batch, toRead.length));
        final infos = await _readInBackground(chunk);
        _upsert(infos, found);
        scanDone = math.min(i + batch, toRead.length);
        if (scanDone % 500 == 0 || scanDone == toRead.length) _load();
        notifyListeners();
      }
      if (firstImport && toRead.isNotEmpty) _setNewSince(DateTime.now().millisecondsSinceEpoch);
      _load();
    } catch (e) {
      lastError = 'Scan failed: $e';
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  void _upsert(List<Map<String, Object?>> infos, Map<String, List<int>> stats) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('BEGIN');
    final stmt = _db.prepare('''
      INSERT INTO tracks(path, title, artist, album, album_artist, genre, track_no, disc_no, year,
                         duration_ms, bitrate, rating, mtime, size, date_added, mb_album_id)
      VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(path) DO UPDATE SET
        title = excluded.title, artist = excluded.artist, album = excluded.album,
        album_artist = excluded.album_artist, genre = excluded.genre,
        track_no = excluded.track_no, disc_no = excluded.disc_no, year = excluded.year,
        duration_ms = excluded.duration_ms, bitrate = excluded.bitrate,
        rating = excluded.rating, mtime = excluded.mtime, size = excluded.size,
        mb_album_id = excluded.mb_album_id''');
    for (final m in infos) {
      final st = stats[m['path']] ?? [0, 0];
      stmt.execute([
        m['path'], m['title'], m['artist'], m['album'], m['album_artist'], m['genre'],
        m['track_no'], m['disc_no'], m['year'], m['duration_ms'], m['bitrate'], m['rating'],
        st[0], st[1], now, m['mb_album_id'] ?? '',
      ]);
    }
    stmt.dispose();
    _db.execute('COMMIT');
  }

  /// Adds (or refreshes) specific files, e.g. new downloads.
  Future<void> addFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    paths.forEach(ArtworkCache.evict);
    final infos = await _readInBackground(paths);
    final stats = <String, List<int>>{};
    for (final path in paths) {
      try {
        final st = File(path).statSync();
        stats[path] = [st.modified.millisecondsSinceEpoch, st.size];
      } catch (_) {}
    }
    _upsert(infos, stats);
    _load();
    notifyListeners();
  }

  /// Adds dropped files and folders to the library, copying anything from
  /// outside the music folder into it (see [importPathsSync]).
  Future<ImportResult> importPaths(List<String> dropped) async {
    final folder = musicFolder;
    if (folder == null) throw StateError('Choose a music folder first.');
    importing = true;
    notifyListeners();
    try {
      final r = await Isolate.run(() => importPathsSync(dropped, folder));
      final paths = (r[0] as List).cast<String>();
      for (var i = 0; i < paths.length; i += 200) {
        await addFiles(paths.sublist(i, math.min(i + 200, paths.length)));
      }
      return ImportResult(paths, r[1] as int, r[2] as int);
    } finally {
      importing = false;
      notifyListeners();
    }
  }

  List<String> get sharedFolders {
    final raw = getSetting('shared_folders');
    if (raw == null || raw.isEmpty) return [];
    return raw.split('\n').where((s) => s.isNotEmpty).toList();
  }

  Quality get quality => Quality.parse(getSetting('quality'));
  set quality(Quality q) => setSetting('quality', q.name);

  set sharedFolders(List<String> folders) => setSetting('shared_folders', folders.join('\n'));

  final _perfectTens = StreamController<int>.broadcast();

  /// Fires (with how many songs) whenever songs that weren't 10 are rated 10.
  Stream<int> get perfectTens => _perfectTens.stream;

  final _milestones = StreamController<int>.broadcast();

  /// Fires (with the percentage, see [kLibraryMilestones]) when a rating takes the library past a milestone.
  Stream<int> get libraryMilestones => _milestones.stream;

  /// How many songs in the library have a rating.
  int get ratedCount => tracks.where((t) => t.rating != null).length;

  /// Writes the rating into each file, then updates the index.
  /// Returns how many files could not be written.
  Future<int> setRating(List<Track> list, double? rating) async {
    final value = rating == null ? null : normalizeRating(rating);
    final ratedBefore = ratedCount;
    var failed = 0, newTens = 0;
    for (final t in list) {
      final wasTen = t.rating == 10;
      final ok = await _writeRatingInBackground(t.path, value);
      if (!ok) {
        failed++;
        continue;
      }
      final st = File(t.path).statSync();
      _db.execute('UPDATE tracks SET rating = ?, mtime = ?, size = ? WHERE id = ?',
          [value, st.modified.millisecondsSinceEpoch, st.size, t.id]);
      t.rating = value;
      for (final same in tracks) {
        if (same.id == t.id && !identical(same, t)) same.rating = value;
      }
      if (value == 10 && !wasTen) newTens++;
    }
    notifyListeners();
    if (newTens > 0) _perfectTens.add(newTens);
    final milestone = libraryMilestoneCrossed(ratedBefore, ratedCount, tracks.length);
    if (milestone != null) _milestones.add(milestone);
    return failed;
  }

  void recordPlay(Track t) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('UPDATE tracks SET play_count = play_count + 1, last_played = ? WHERE id = ?', [now, t.id]);
    for (final same in tracks) {
      if (same.id == t.id) {
        same.playCount++;
        same.lastPlayed = now;
      }
    }
    if (!tracks.any((x) => identical(x, t))) {
      t.playCount++;
      t.lastPlayed = now;
    }
    notifyListeners();
  }
}
