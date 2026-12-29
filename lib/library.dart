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
import 'timeline.dart';
import 'trash.dart';
import 'undo.dart';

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

enum SortKey { track, title, artist, album, genre, year, time, rating, plays, added, albumAverage, path }

/// How many "ghost" songs at your library-wide average each album's score is padded with (see [bayesianScore]).
/// The bigger it is, the more a short album or EP has to prove before it ranks with long albums.
/// The same for everyone: there's no setting for it.
const kScoreWeight = 10;

/// What every score is pulled toward: the average of every rated song in the library, and how hard
/// (the number of ghost songs, [weight]).
class RatingPrior {
  const RatingPrior(this.mean, this.weight);

  /// Builds the prior from the whole library. With nothing rated there's nothing to pull toward.
  factory RatingPrior.of(Iterable<Track> library, {int weight = kScoreWeight}) {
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

final _singleName = RegExp(r'(\s[-–—]\s*single|[(\[]single[)\]])\s*$', caseSensitive: false);

final _epName = RegExp(r'\bE\.?P\.?[)\]]?\s*$', caseSensitive: false);
final _titleExtras = RegExp(r'\([^)]*\)|\[[^\]]*\]|\s(feat|ft|featuring)\b.*$', caseSensitive: false);
final _notLetters = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// A song or album name with "(Remix)", "feat. X", punctuation and capitals out of the way.
String _bareTitle(String s) => s.replaceAll(_titleExtras, '').toLowerCase().replaceAll(_notLetters, '');

/// Whether an album called [name] with the songs [titles] is a single. Singles never get an album score or a
/// place in a ranking. It is one when:
/// - it has one song, or its name ends in "- Single" or "(Single)";
/// - it has two songs (a single and its B-side), unless its name ends in "EP";
/// - it has three songs and is named after one of them, unless its name ends in "EP".
bool isSingle(String name, List<String> titles) {
  if (titles.length == 1 || _singleName.hasMatch(name)) return true;
  if (titles.length > 3 || _epName.hasMatch(name)) return false;
  if (titles.length == 2) return true;
  final bare = _bareTitle(name);
  return bare.isNotEmpty && titles.any((t) => _bareTitle(t) == bare);
}

/// The [albumKeyOf] of every single in [library]. Pass the whole library, not just the songs shown, so an album
/// with one song matching a search isn't taken for a single.
Set<String> singleKeys(Iterable<Track> library) {
  final titles = <String, List<String>>{}, name = <String, String>{};
  for (final t in library) {
    final k = albumKeyOf(t);
    (titles[k] ??= []).add(t.title);
    name[k] = t.album;
  }
  return {
    for (final e in titles.entries)
      if (isSingle(name[e.key]!, e.value)) e.key,
  };
}

/// The score of each album in [tracks] (the whole library) that has more than half its songs rated
/// (see [bayesianScore]). Singles have none.
Map<String, double> albumScores(Iterable<Track> tracks, RatingPrior prior) {
  final singles = singleKeys(tracks);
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
      if (!singles.contains(e.key) && hasEnoughRatedForScore(e.value, count[e.key]!))
        e.key: bayesianScore(sum[e.key]!, e.value, prior)!,
  };
}

/// Where the album the songs shown belong to ranks among every scored album in [scores] (see [albumScores]), best
/// first, for the line under the song list. Albums with the same score share a place. Null when the songs aren't
/// all from one album, or it has no score.
({int rank, int total})? albumRank(List<Track> songs, Map<String, double> scores) {
  if (songs.isEmpty) return null;
  final key = albumKeyOf(songs.first);
  final score = scores[key];
  if (score == null || songs.any((t) => albumKeyOf(t) != key)) return null;
  return (rank: 1 + scores.values.where((s) => s > score).length, total: scores.length);
}

/// Every scored album's place, by key (see [albumRank]), for the number on its cover.
Map<String, int> albumRanks(Map<String, double> scores) {
  final order = scores.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  final ranks = <String, int>{};
  for (var i = 0; i < order.length; i++) {
    final tied = i > 0 && order[i].value == order[i - 1].value;
    ranks[order[i].key] = tied ? ranks[order[i - 1].key]! : i + 1;
  }
  return ranks;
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
    if (key == SortKey.year) {
      // Songs without a year go last whichever way it's sorted.
      final ya = releaseYear(a.year), yb = releaseYear(b.year);
      if ((ya == null) != (yb == null)) return ya == null ? 1 : -1;
    }
    var c = switch (key) {
      SortKey.track => (a.trackNo ?? 0).compareTo(b.trackNo ?? 0),
      SortKey.title => _cmpStr(a.title, b.title),
      SortKey.artist => _cmpStr(a.browseArtist, b.browseArtist),
      SortKey.album => _albumOrder(a, b),
      SortKey.genre => _cmpStr(a.genre, b.genre),
      SortKey.year => (releaseYear(a.year) ?? 0).compareTo(releaseYear(b.year) ?? 0),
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

  /// What Cmd+Z takes back: ratings, song info, artwork, playlists and songs moved to the Trash.
  final undoHistory = UndoSteps();

  /// Where deleted songs go. Tests swap in their own.
  @visibleForTesting
  SystemTrash trash = const SystemTrash();

  /// The highest song and playlist ids used so far. Ids are never used again while Lemon is open, so undoing
  /// something can't land on a newer song or playlist.
  int _lastTrackId = 0, _lastPlaylistId = 0;

  /// Where Lemon keeps its own files (the database, playlist photos).
  String? _dataDir;

  Future<void> open() async {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    _dataDir = dir.path;
    openDatabase(sqlite3.open(p.join(dir.path, 'lemon.db')));
  }

  @visibleForTesting
  Database get debugDatabase => _db;

  /// Sets up [db] (the app's file, or an in-memory one in tests) and reads everything from it.
  void openDatabase(Database db, {String? dataDir}) {
    if (dataDir != null) _dataDir = dataDir;
    _db = db;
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
    final plCols = _db.select('PRAGMA table_info(playlists)').map((r) => r['name'] as String).toSet();
    for (final (col, type) in [
      ('parent_id', 'INTEGER'),
      ('position', 'INTEGER NOT NULL DEFAULT 0'),
      ('description', "TEXT NOT NULL DEFAULT ''"),
      ('dates', "TEXT NOT NULL DEFAULT ''"),
      ('photo', 'TEXT'),
    ]) {
      if (!plCols.contains(col)) _db.execute('ALTER TABLE playlists ADD COLUMN $col $type');
    }
    final ptCols = _db.select('PRAGMA table_info(playlist_tracks)').map((r) => r['name'] as String).toSet();
    if (!ptCols.contains('note')) _db.execute('ALTER TABLE playlist_tracks ADD COLUMN note TEXT');
    musicFolder = getSetting('music_folder');
    final since = int.tryParse(getSetting('new_since') ?? '');
    if (since == null) {
      _setNewSince(DateTime.now().millisecondsSinceEpoch);
    } else {
      newSince = since;
    }
    int lastId(String table) => _db.select('SELECT MAX(id) AS id FROM $table').first['id'] as int? ?? 0;
    _lastTrackId = lastId('tracks');
    _lastPlaylistId = lastId('playlists');
    _load();
    _loadPlaylists();
    _sweepPlaylistPhotos();
  }

  String? getSetting(String key) {
    final r = _db.select('SELECT value FROM settings WHERE key = ?', [key]);
    return r.isEmpty ? null : r.first['value'] as String?;
  }

  void setSetting(String key, String value) =>
      _db.execute('INSERT INTO settings(key, value) VALUES(?, ?) '
          'ON CONFLICT(key) DO UPDATE SET value = excluded.value', [key, value]);

  /// Whether album covers show the album's rank in their bottom-left corner. Off until turned on in Settings.
  bool get showAlbumRanks => getSetting('album_ranks') == 'on';
  set showAlbumRanks(bool on) {
    setSetting('album_ranks', on ? 'on' : 'off');
    notifyListeners();
  }

  /// What album and artist scores are pulled toward: the average of every rated song.
  RatingPrior get ratingPrior => RatingPrior.of(tracks);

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
    for (final r in _db.select('SELECT id, name, rules, parent_id, position, description, dates, photo FROM playlists '
        'ORDER BY name COLLATE NOCASE')) {
      final rules = r['rules'] as String?;
      final pl = Playlist(
        r['id'] as int,
        r['name'] as String,
        smart: rules == null ? null : SmartRules.decode(rules),
        parentId: r['parent_id'] as int?,
        position: r['position'] as int? ?? 0,
        description: r['description'] as String? ?? '',
        dates: r['dates'] as String? ?? '',
        photo: r['photo'] as String?,
      );
      if (!pl.isSmart) {
        for (final x
            in _db.select('SELECT track_id, note FROM playlist_tracks WHERE playlist_id = ? ORDER BY position', [pl.id])) {
          final id = x['track_id'] as int;
          pl.trackIds.add(id);
          final note = x['note'] as String?;
          if (note != null && note.isNotEmpty) pl.notes[id] = note;
        }
      }
      playlists.add(pl);
    }
    // A sub-playlist whose parent is gone goes back to the top level.
    final ids = {for (final pl in playlists) pl.id};
    for (final pl in playlists) {
      if (pl.parentId != null && !ids.contains(pl.parentId)) pl.parentId = null;
    }
  }

  /// Playlist pictures stay on disk while undo might want them back. Last time's leftovers go now.
  void _sweepPlaylistPhotos() {
    final data = _dataDir;
    if (data == null) return;
    final used = {for (final pl in playlists) if (pl.photo != null) p.basename(pl.photo!)};
    try {
      final dir = Directory(p.join(data, 'playlist-photos'));
      if (!dir.existsSync()) return;
      for (final f in dir.listSync(followLinks: false)) {
        final name = p.basename(f.path);
        // Only names Lemon itself gives them (see [_keepPhoto]).
        if (f is File && RegExp(r'^\d+-\d+(\.|$)').hasMatch(name) && !used.contains(name)) f.deleteSync();
      }
    } catch (e) {
      debugPrint('Could not tidy playlist pictures: $e');
    }
  }

  // Every playlist as it's saved: its own row, then its songs (id, position, note) in order.
  Map<int, (Row, List<(int, int, String?)>)> _playlistRows() {
    final songs = <int, List<(int, int, String?)>>{};
    for (final r in _db.select('SELECT playlist_id, track_id, position, note FROM playlist_tracks '
        'ORDER BY playlist_id, position, rowid')) {
      (songs[r['playlist_id'] as int] ??= [])
          .add((r['track_id'] as int, r['position'] as int, r['note'] as String?));
    }
    return {
      for (final r in _db.select('SELECT * FROM playlists')) r['id'] as int: (r, songs[r['id'] as int] ?? const []),
    };
  }

  /// Runs [change], which changes playlists, and returns how to put back the ones it changed (null when it changed
  /// none).
  void Function()? _playlistChange(void Function() change) {
    final before = _playlistRows();
    change();
    final after = _playlistRows();
    final changed = {
      for (final id in {...before.keys, ...after.keys})
        if (before[id] == null ||
            after[id] == null ||
            !listEquals(before[id]!.$1.values, after[id]!.$1.values) ||
            !listEquals(before[id]!.$2, after[id]!.$2))
          id: before[id],
    };
    if (changed.isEmpty) return null;
    return () {
      _db.execute('BEGIN');
      changed.forEach((id, old) {
        _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?', [id]);
        _db.execute('DELETE FROM playlists WHERE id = ?', [id]);
        if (old == null) return;
        _insertRow('playlists', old.$1);
        for (final (track, position, note) in old.$2) {
          // Songs that have left the library since stay out.
          _db.execute(
              'INSERT INTO playlist_tracks(playlist_id, track_id, position, note) '
              'SELECT ?, id, ?, ? FROM tracks WHERE id = ?',
              [id, position, note, track]);
        }
      });
      _db.execute('COMMIT');
      _loadPlaylists();
    };
  }

  void _insertRow(String table, Row row) => _db.execute(
      'INSERT INTO $table(${row.keys.join(', ')}) VALUES(${List.filled(row.length, '?').join(', ')})', row.values);

  bool _inUndoable = false;

  /// Runs [change] to the playlists as one thing Cmd+Z can take back, called [label].
  T undoablePlaylists<T>(String label, T Function() change) {
    if (_inUndoable) return change(); // part of a bigger change
    _inUndoable = true;
    late T result;
    final void Function()? putBack;
    try {
      putBack = _playlistChange(() => result = change());
    } finally {
      _inUndoable = false;
    }
    if (putBack != null) {
      undoHistory.add(UndoStep(label, () async {
        putBack!();
        notifyListeners();
        return 0;
      }));
    }
    return result;
  }

  static String _songs(List<Track> list) => list.length == 1 ? '“${list.first.title}”' : '${list.length} songs';

  /// Undoes the last thing done. Null when there's nothing to undo.
  Future<UndoResult?> undo() => undoHistory.undo();

  /// The loaded copy of [pl] (playlists are read again after most changes, so a kept one can be out of date).
  Playlist _current(Playlist pl) => playlists.firstWhere((p) => p.id == pl.id, orElse: () => pl);

  /// A new playlist, at the top level or (with [parent]) as the last sub-playlist inside [parent].
  Playlist createPlaylist(String name, {SmartRules? smart, List<Track> tracks = const [], Playlist? parent}) {
    return undoablePlaylists('making “$name”', () {
      final position = parent == null ? 0 : childPlaylists(parent.id, playlists).length;
      final id = ++_lastPlaylistId;
      _db.execute('INSERT INTO playlists(id, name, rules, parent_id, position) VALUES(?, ?, ?, ?, ?)',
          [id, name, smart?.encode(), parent?.id, position]);
      _loadPlaylists();
      final pl = playlists.firstWhere((p) => p.id == id);
      if (tracks.isNotEmpty) addToPlaylist(pl, tracks);
      notifyListeners();
      return pl;
    });
  }

  void renamePlaylist(Playlist pl, String name) {
    undoablePlaylists('renaming “${pl.name}”', () {
      _db.execute('UPDATE playlists SET name = ? WHERE id = ?', [name, pl.id]);
      _loadPlaylists();
      notifyListeners();
    });
  }

  /// Saves a playlist's name, dates and description, and with [photo], its picture ('' takes it away).
  Future<void> updatePlaylistDetails(Playlist pl,
      {required String name, required String dates, required String description, String? photo}) async {
    final kept = photo == null || photo.isEmpty ? null : await _keepPhoto(pl, photo);
    undoablePlaylists('changes to “${pl.name}”', () {
      _db.execute('UPDATE playlists SET name = ?, dates = ?, description = ? WHERE id = ?',
          [name, dates.trim(), description.trim(), pl.id]);
      if (photo != null) _db.execute('UPDATE playlists SET photo = ? WHERE id = ?', [kept, pl.id]);
      _loadPlaylists();
      notifyListeners();
    });
  }

  /// Gives a playlist its own picture (a copy of [source]), or takes it away (null).
  Future<void> setPlaylistPhoto(Playlist pl, String? source) async {
    final kept = source == null ? null : await _keepPhoto(pl, source);
    undoablePlaylists('the picture change for “${pl.name}”', () {
      _db.execute('UPDATE playlists SET photo = ? WHERE id = ?', [kept, pl.id]);
      _loadPlaylists();
      notifyListeners();
    });
  }

  /// Copies [source] into Lemon's own folder. The picture it replaces stays there for undo until Lemon next opens
  /// (see [_sweepPlaylistPhotos]).
  Future<String> _keepPhoto(Playlist pl, String source) async {
    final dir = Directory(p.join(_dataDir ?? Directory.systemTemp.path, 'playlist-photos'));
    await dir.create(recursive: true);
    final kept = p.join(dir.path, '${pl.id}-${DateTime.now().millisecondsSinceEpoch}${p.extension(source).toLowerCase()}');
    await File(source).copy(kept);
    return kept;
  }

  /// Moves [pl] inside [parent] (as its last sub-playlist), or to the top level when [parent] is null.
  /// Refuses to move a playlist into itself or into one of its own sub-playlists.
  bool movePlaylist(Playlist pl, Playlist? parent) {
    return undoablePlaylists('moving “${pl.name}”', () {
      pl = _current(pl);
      if (parent != null && !canNest(pl, parent, playlists)) return false;
      final position = parent == null ? 0 : childPlaylists(parent.id, playlists).where((c) => c.id != pl.id).length;
      _db.execute('UPDATE playlists SET parent_id = ?, position = ? WHERE id = ?', [parent?.id, position, pl.id]);
      _loadPlaylists();
      notifyListeners();
      return true;
    });
  }

  /// Puts [pl] just before (or, with [after], just after) the sub-playlist [beside], in the same parent. [pl] can
  /// come from anywhere: it moves into that parent if it isn't already there. Refuses a move that would put a
  /// playlist inside itself, and does nothing beside a top-level playlist (the top level is in name order).
  bool placePlaylist(Playlist pl, Playlist beside, {bool after = false}) {
    return undoablePlaylists('moving “${pl.name}”', () {
      pl = _current(pl);
      beside = _current(beside);
      final parentId = beside.parentId;
      if (parentId == null || pl.id == beside.id) return false;
      final parent = playlists.where((p) => p.id == parentId).firstOrNull;
      if (parent == null || !canNest(pl, parent, playlists)) return false;
      final siblings = childPlaylists(parentId, playlists).where((s) => s.id != pl.id).toList();
      final at = siblings.indexWhere((s) => s.id == beside.id);
      siblings.insert(after ? at + 1 : at, pl);
      _db.execute('BEGIN');
      _db.execute('UPDATE playlists SET parent_id = ? WHERE id = ?', [parentId, pl.id]);
      for (var k = 0; k < siblings.length; k++) {
        _db.execute('UPDATE playlists SET position = ? WHERE id = ?', [k, siblings[k].id]);
      }
      _db.execute('COMMIT');
      _loadPlaylists();
      notifyListeners();
      return true;
    });
  }

  /// Moves a sub-playlist one place earlier ([by] = -1) or later (1) among its parent's.
  void reorderPlaylist(Playlist pl, int by) {
    undoablePlaylists('moving “${pl.name}”', () {
      pl = _current(pl);
      final siblings = childPlaylists(pl.parentId, playlists);
      if (pl.parentId == null) return; // the top level is in name order
      final i = siblings.indexWhere((s) => s.id == pl.id);
      final j = i + by;
      if (i < 0 || j < 0 || j >= siblings.length) return;
      siblings.insert(j, siblings.removeAt(i));
      _db.execute('BEGIN');
      for (var k = 0; k < siblings.length; k++) {
        _db.execute('UPDATE playlists SET position = ? WHERE id = ?', [k, siblings[k].id]);
      }
      _db.execute('COMMIT');
      _loadPlaylists();
      notifyListeners();
    });
  }

  void updateRules(Playlist pl, SmartRules rules) {
    undoablePlaylists('changes to “${pl.name}”', () {
      _db.execute('UPDATE playlists SET rules = ? WHERE id = ?', [rules.encode(), pl.id]);
      _loadPlaylists();
      notifyListeners();
    });
  }

  /// Deletes [pl]. Its sub-playlists move up into its place (they aren't deleted with it).
  void deletePlaylist(Playlist pl) {
    undoablePlaylists('deleting “${pl.name}”', () {
      pl = _current(pl);
      final children = childPlaylists(pl.id, playlists);
      var position = pl.parentId == null ? 0 : childPlaylists(pl.parentId, playlists).length;
      _db.execute('BEGIN');
      for (final c in children) {
        _db.execute('UPDATE playlists SET parent_id = ?, position = ? WHERE id = ?', [pl.parentId, position++, c.id]);
      }
      _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?', [pl.id]);
      _db.execute('DELETE FROM playlists WHERE id = ?', [pl.id]);
      _db.execute('COMMIT');
      _loadPlaylists();
      notifyListeners();
    });
  }

  /// Sets (or, when empty, clears) the note on [track] in [pl]: why it's there.
  void setNote(Playlist pl, Track track, String note) {
    undoablePlaylists('the note on “${track.title}”', () {
      pl = _current(pl);
      final n = note.trim();
      _db.execute('UPDATE playlist_tracks SET note = ? WHERE playlist_id = ? AND track_id = ?',
          [n.isEmpty ? null : n, pl.id, track.id]);
      if (n.isEmpty) {
        pl.notes.remove(track.id);
      } else {
        pl.notes[track.id] = n;
      }
      notifyListeners();
    });
  }

  /// The note for [track] and the playlist it's on, looking in [within] (and its sub-playlists) first, then in
  /// every playlist. Null when no playlist has a note for it.
  ({String note, Playlist playlist})? noteFor(Track track, {Playlist? within}) {
    final first = within == null ? const <Playlist>[] : playlistTree(within, playlists);
    for (final pl in [...first, ...playlists]) {
      final n = pl.notes[track.id];
      if (n != null) return (note: n, playlist: pl);
    }
    return null;
  }

  /// Adds [add] to the end of [pl], skipping songs already in it. Returns how many were added.
  int addToPlaylist(Playlist pl, List<Track> add) {
    return undoablePlaylists('adding ${_songs(add)} to “${pl.name}”', () {
      pl = _current(pl);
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
    });
  }

  /// Puts [songs] into [target] before its song at [index] (counted in [target]'s own songs; its length for the
  /// end), keeping their order. Songs already in [target] move there. Songs in another playlist inside [within]
  /// move out of it (their notes come along), so dragging between sub-playlists moves rather than copies.
  void placeInPlaylist(Playlist target, List<Track> songs, int index, {Playlist? within}) {
    undoablePlaylists('moving ${_songs(songs)} in “${target.name}”', () {
      target = _current(target);
      if (target.isSmart) return;
      final ids = <int>[];
      for (final t in songs) {
        if (!ids.contains(t.id)) ids.add(t.id);
      }
      if (ids.isEmpty) return;
      final notes = <int, String>{};
      _db.execute('BEGIN');
      if (within != null) {
        for (final other in playlistTree(within, playlists)) {
          if (other.id == target.id || other.isSmart || !other.trackIds.any(ids.contains)) continue;
          for (final id in ids) {
            final n = other.notes.remove(id);
            if (n != null) notes[id] = n;
            _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?', [other.id, id]);
          }
          other.trackIds.removeWhere(ids.contains);
          for (var i = 0; i < other.trackIds.length; i++) {
            _db.execute('UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?',
                [i, other.id, other.trackIds[i]]);
          }
        }
      }
      var at = index.clamp(0, target.trackIds.length);
      at -= target.trackIds.take(at).where(ids.contains).length;
      target.trackIds.removeWhere(ids.contains);
      target.trackIds.insertAll(at, ids);
      for (final e in notes.entries) {
        target.notes.putIfAbsent(e.key, () => e.value);
      }
      _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ?', [target.id]);
      for (var i = 0; i < target.trackIds.length; i++) {
        final id = target.trackIds[i];
        _db.execute('INSERT INTO playlist_tracks(playlist_id, track_id, position, note) VALUES(?, ?, ?, ?)',
            [target.id, id, i, target.notes[id]]);
      }
      _db.execute('COMMIT');
      notifyListeners();
    });
  }

  /// Takes songs out of [pl] and out of any sub-playlist inside it.
  void removeFromPlaylist(Playlist pl, List<Track> remove) {
    undoablePlaylists('removing ${_songs(remove)} from “${pl.name}”', () {
      pl = _current(pl);
      final ids = remove.map((t) => t.id).toSet();
      _db.execute('BEGIN');
      for (final each in playlistTree(pl, playlists)) {
        if (each.isSmart || !each.trackIds.any(ids.contains)) continue;
        each.trackIds.removeWhere(ids.contains);
        each.notes.removeWhere((id, _) => ids.contains(id));
        for (final id in ids) {
          _db.execute('DELETE FROM playlist_tracks WHERE playlist_id = ? AND track_id = ?', [each.id, id]);
        }
        for (var i = 0; i < each.trackIds.length; i++) {
          _db.execute('UPDATE playlist_tracks SET position = ? WHERE playlist_id = ? AND track_id = ?',
              [i, each.id, each.trackIds[i]]);
        }
      }
      _db.execute('COMMIT');
      notifyListeners();
    });
  }

  /// Moves songs' files to the Trash (the Recycle Bin on Windows; deleted for
  /// good on Android) and forgets them.
  /// A folder left with no music in it (only cover art and the like) goes too.
  /// Returns how many files could not be removed.
  Future<int> trashTracks(List<Track> list) => undoHistory.track(_trashTracks(list));

  Future<int> _trashTracks(List<Track> list) async {
    var failed = 0;
    final gone = <Track, String?>{}; // where each one is in the Trash
    final onDisk = <int>{};
    for (final t in list) {
      try {
        final there = await File(t.path).exists();
        gone[t] = there ? await trash.move(t.path) : null;
        if (there) onDisk.add(t.id);
      } catch (e) {
        debugPrint('Could not remove ${t.path}: $e');
        failed++;
      }
    }
    final folders = <String, String?>{};
    for (final dir in {for (final t in gone.keys) p.dirname(t.path)}) {
      try {
        if (leftoverFolder(dir, musicFolder)) folders[dir] = await trash.move(dir);
      } catch (e) {
        debugPrint('Could not remove folder $dir: $e');
      }
    }
    final rows = <Row>[];
    final playlistsBack = _playlistChange(() {
      for (final t in gone.keys) {
        rows.addAll(_db.select('SELECT * FROM tracks WHERE id = ?', [t.id]));
        _db.execute('DELETE FROM tracks WHERE id = ?', [t.id]);
        _db.execute('DELETE FROM playlist_tracks WHERE track_id = ?', [t.id]);
      }
    });
    if (onDisk.isNotEmpty && trash.canRestore) {
      final songs = {for (final e in gone.entries) if (onDisk.contains(e.key.id)) e.key: e.value};
      undoHistory.add(UndoStep('moving ${_songs(songs.keys.toList())} to the $trashName',
          () => _untrash(songs, folders, rows, playlistsBack)));
    }
    _load();
    _loadPlaylists();
    notifyListeners();
    return failed;
  }

  /// Puts songs back from the Trash: their files (and the folders that went with them), then their places in the
  /// library and in playlists. Returns how many files couldn't come back.
  Future<int> _untrash(
      Map<Track, String?> songs, Map<String, String?> folders, List<Row> rows, void Function()? playlistsBack) async {
    // Folders first, with their cover art, so the songs have somewhere to go.
    for (final e in folders.entries) {
      try {
        await trash.restore(e.key, e.value);
      } catch (err) {
        debugPrint('Could not put back folder ${e.key}: $err');
      }
    }
    var failed = 0;
    for (final e in songs.entries) {
      try {
        await trash.restore(e.key.path, e.value);
      } catch (err) {
        debugPrint('Could not put back ${e.key.path}: $err');
        failed++;
        continue;
      }
      // A scan may have found the file already: the row it had before (plays, date added) wins.
      _db.execute('DELETE FROM tracks WHERE path = ?', [e.key.path]);
      for (final r in rows) {
        if (r['id'] == e.key.id) _insertRow('tracks', r);
      }
    }
    playlistsBack?.call();
    _load();
    _loadPlaylists();
    notifyListeners();
    return failed;
  }

  /// Where screenshot mode pretends the music lives.
  static String get demoMusicFolder => Platform.isWindows ? r'C:\Users\you\Music\Lemon' : '/Users/you/Music/Lemon';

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

  /// The songs of [pl] alone, not counting its sub-playlists.
  List<Track> ownTracksFor(Playlist pl) {
    if (pl.isSmart) return pl.smart!.apply(tracks);
    final byId = {for (final t in tracks) t.id: t};
    return [for (final id in pl.trackIds) if (byId[id] != null) byId[id]!];
  }

  /// Every song in [pl]: its own, then each sub-playlist's in order. A song in more than one is listed once.
  List<Track> tracksFor(Playlist pl) {
    final seen = <int>{};
    return [
      for (final each in playlistTree(pl, playlists))
        for (final t in ownTracksFor(each))
          if (seen.add(t.id)) t,
    ];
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
      INSERT INTO tracks(id, path, title, artist, album, album_artist, genre, track_no, disc_no, year,
                         duration_ms, bitrate, rating, mtime, size, date_added, mb_album_id)
      VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
        ++_lastTrackId, m['path'], m['title'], m['artist'], m['album'], m['album_artist'], m['genre'],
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

  /// Changes the tags of songs' files: [jobs] is each file with its new fields, and [picture] or [removePicture]
  /// changes the artwork of all of them. [label] names it for Cmd+Z. Returns how many files could not be written.
  Future<int> writeTags(String label, List<(String, Map<String, String>)> jobs,
      {Uint8List? picture, String pictureMime = 'image/jpeg', bool removePicture = false}) {
    return undoHistory.track(() async {
      final r = await writeFieldsKeepingOld(jobs, picture: picture, pictureMime: pictureMime, removePicture: removePicture);
      final ids = {for (final t in tracks) t.path: t.id};
      final old = [for (final o in r.old) if (ids[o.path] != null) (ids[o.path]!, o)];
      if (old.isNotEmpty) {
        final pictures = Set<Uint8List>.identity()..addAll([for (final (_, o) in old) ...o.pictures]);
        undoHistory.add(UndoStep(label, () => _restoreTags(old), bytes: pictures.fold(0, (n, d) => n + d.length)));
      }
      await addFiles([for (final (path, _) in jobs) path]);
      return r.failed;
    }());
  }

  Future<int> _restoreTags(List<(int, OldFields)> old) async {
    // By song, not by path: the music folder may have moved since.
    final paths = {for (final t in tracks) t.id: t.path};
    final jobs = [for (final (id, o) in old) if (paths[id] != null) (paths[id]!, o)];
    final failed = await restoreFieldsInBackground(jobs);
    await addFiles([for (final (path, _) in jobs) path]);
    return failed + old.length - jobs.length;
  }

  /// Writes the rating into each file, then updates the index.
  /// Returns how many files could not be written.
  /// Ratings with the same [group], one straight after the other, are undone together.
  Future<int> setRating(List<Track> list, double? rating, {Object? group}) =>
      undoHistory.track(_setRating(list, rating, group));

  /// The ratings the newest rating step goes back to, by song id.
  Map<int, double?> _ratingsBefore = {};

  Future<int> _setRating(List<Track> list, double? rating, Object? group) async {
    final value = rating == null ? null : normalizeRating(rating);
    final ratedBefore = ratedCount;
    var failed = 0, newTens = 0;
    final last = undoHistory.last;
    final joins = group != null && identical(last?.group, group);
    // Joining the rating before it: what the songs had before that one is what undo goes back to.
    final before = joins ? _ratingsBefore : _ratingsBefore = {};
    for (final t in list) {
      before.putIfAbsent(t.id, () => t.rating);
    }
    final step = UndoStep('rating ${_songs(list)}', () => _restoreRatings(before), group: group);
    if (!joins && before.isNotEmpty) undoHistory.add(step);
    for (final t in list) {
      final wasTen = t.rating == 10;
      if (!await _rateFile(t, value)) {
        failed++;
        if (!joins) before.remove(t.id);
        continue;
      }
      if (value == 10 && !wasTen) newTens++;
    }
    if (!joins && before.isEmpty) undoHistory.discard(step);
    notifyListeners();
    if (newTens > 0) _perfectTens.add(newTens);
    final milestone = libraryMilestoneCrossed(ratedBefore, ratedCount, tracks.length);
    if (milestone != null) _milestones.add(milestone);
    return failed;
  }

  Future<bool> _rateFile(Track t, double? value) async {
    if (!await _writeRatingInBackground(t.path, value)) return false;
    final st = File(t.path).statSync();
    _db.execute('UPDATE tracks SET rating = ?, mtime = ?, size = ? WHERE id = ?',
        [value, st.modified.millisecondsSinceEpoch, st.size, t.id]);
    t.rating = value;
    for (final same in tracks) {
      if (same.id == t.id && !identical(same, t)) same.rating = value;
    }
    return true;
  }

  Future<int> _restoreRatings(Map<int, double?> before) async {
    var failed = 0;
    final byId = {for (final t in tracks) t.id: t};
    for (final e in before.entries) {
      final t = byId[e.key];
      if (t == null || !await _rateFile(t, e.value)) failed++;
    }
    notifyListeners();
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
