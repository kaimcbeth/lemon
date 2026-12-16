// Download queue: asks peers for files, receives them, converts them to
// chosen quality into the music folder, and adds them to the library.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:ffmpeg_kit_flutter_new_audio/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_audio/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'id3.dart';
import 'library.dart';
import 'soulseek/client.dart';
import 'soulseek/protocol.dart';
import 'tags.dart';
import 'youtube.dart';

enum DlState { requesting, queued, transferring, converting, done, failed }

class DownloadItem {
  DownloadItem(this.user, this.file, this.albumFolder);
  final String user;
  final SlskFile file;
  String albumFolder;
  DlState state = DlState.requesting;
  int size = 0;
  int received = 0;
  int? place;
  int? token;
  int attempts = 0;
  String? error;
  String? output;

  /// Set for a YouTube download: the video it comes from.
  String? youtubeId;

  /// A passing status line that replaces the usual one (e.g. one-time setup).
  String? note;

  /// The song's name once known (YouTube downloads learn it after starting).
  String? title;

  bool get isYouTube => youtubeId != null;
  String get remotePath => file.path;
  String get name => title ?? file.name;
  double get progress => size <= 0 ? 0 : (received / size).clamp(0.0, 1.0);
  bool get finished => state == DlState.done || state == DlState.failed;

  String get statusText => note ?? switch (state) {
        DlState.requesting => isYouTube ? 'Looking up the video…' : 'Asking $user…',
        DlState.queued when isYouTube => 'Waiting its turn',
        DlState.queued => place == null || place == 0 ? 'Queued by $user' : 'Queued (#$place in $user\'s line)',
        DlState.transferring => '${(progress * 100).round()}%',
        DlState.converting => 'Adding to library…',
        DlState.done => 'Done',
        DlState.failed => 'Failed${error == null ? '' : ': $error'}',
      };
}

String _safeName(String s) {
  final cleaned = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
  return cleaned.isEmpty ? 'Untitled' : cleaned;
}

/// Puts a downloaded file into the library at [output] in the chosen quality.
/// Never makes a file bigger for nothing: an MP3 already at or below the
/// chosen bitrate is moved as it is.
Future<void> convertForLibrary(String input, String output, Quality quality) async {
  await Directory(p.dirname(output)).create(recursive: true);
  final inExt = p.extension(input).replaceFirst('.', '').toLowerCase();
  final outExt = p.extension(output).replaceFirst('.', '').toLowerCase();
  if (inExt == outExt && (inExt == 'flac' || quality == Quality.original)) {
    await _move(input, output);
    return;
  }
  if (inExt == 'mp3' && outExt == 'mp3') {
    final info = await Isolate.run(() => readTrackFile(input));
    final br = (info?['bitrate'] as int?) ?? 0;
    final target = quality == Quality.original ? 100000 : quality.kbps;
    if (br > 0 && br <= target + 2) {
      await _move(input, output);
      return;
    }
  }
  Future<bool> run(List<String> args) async {
    final session = await FFmpegKit.executeWithArguments(args);
    return ReturnCode.isSuccess(await session.getReturnCode());
  }

  final kbps = quality == Quality.original ? 320 : quality.kbps;
  final codec = outExt == 'flac'
      ? ['-c:a', 'flac']
      : ['-c:a', 'libmp3lame', '-b:a', '${kbps}k', '-id3v2_version', '3'];
  final base = ['-y', '-hide_banner', '-i', input, '-map_metadata', '0'];
  // First try keeping the album art; some files have odd art streams, so
  // fall back to audio only.
  var ok = await run([
    ...base, '-map', '0:a:0', '-map', '0:v:0?', '-c:v', 'copy', '-disposition:v', 'attached_pic', ...codec, output,
  ]);
  if (!ok) ok = await run([...base, '-map', '0:a:0', '-vn', ...codec, output]);
  if (!ok) throw Exception('conversion failed');
  try {
    await File(input).delete();
  } catch (_) {}
}

Future<void> _move(String from, String to) async {
  try {
    await File(from).rename(to);
  } on FileSystemException {
    await File(from).copy(to);
    await File(from).delete();
  }
}

class DownloadManager extends ChangeNotifier implements DownloadHooks {
  DownloadManager(this.client, this.library) {
    client.downloads = this;
  }

  final SoulseekClient client;
  final LibraryStore library;
  final List<DownloadItem> items = [];
  DateTime _lastNotify = DateTime(0);
  Timer? _importTimer;
  final List<String> _toImport = [];

  int get activeCount => items.where((i) => !i.finished).length;

  /// Downloads [files] from [user]; [albumFolder] names the folder they go in.
  void add(String user, List<SlskFile> files, String albumFolder, {bool request = true}) {
    for (final f in files) {
      if (items.any((i) => i.user == user && i.remotePath == f.path && i.state != DlState.failed)) continue;
      final item = DownloadItem(user, f, albumFolder)..size = f.size;
      items.add(item);
      if (request) _request(item);
    }
    notifyListeners();
  }

  void retry(DownloadItem item) {
    item
      ..attempts = 0
      ..received = 0;
    if (item.isYouTube) {
      _queueYouTube(item);
    } else {
      _request(item);
    }
  }

  // ---------------------------------------------------------------- YouTube

  YouTubeFetcher? _yt;
  YouTubeFetcher get youtube => _yt ??= YouTubeFetcher();
  final List<DownloadItem> _ytQueue = [];
  bool _ytBusy = false;

  /// Downloads the MP3 of a YouTube video, or of every video in a playlist.
  /// Returns how many songs were added to the list. Throws [FormatException]
  /// if [link] isn't a YouTube link.
  Future<int> addYouTube(String link) async {
    final parsed = YouTubeLink.parse(link);
    final List<String> ids;
    switch (parsed) {
      case null:
        throw const FormatException("That doesn't look like a YouTube link");
      case YouTubeVideoLink(:final id):
        ids = [id];
      case YouTubePlaylistLink(:final id):
        ids = await youtube.source.playlistVideos(id);
    }
    var added = 0;
    for (final id in ids) {
      if (items.any((i) => i.youtubeId == id && i.state != DlState.failed)) continue;
      final item = DownloadItem('YouTube', SlskFile('youtube\\$id', 0), 'YouTube')
        ..youtubeId = id
        ..title = 'YouTube video $id';
      items.add(item);
      _queueYouTube(item);
      added++;
    }
    notifyListeners();
    return added;
  }

  void _queueYouTube(DownloadItem item) {
    item
      ..state = DlState.queued
      ..error = null;
    if (!_ytQueue.contains(item)) _ytQueue.add(item);
    notifyListeners();
    _runYouTube();
  }

  /// One video at a time, so a long playlist doesn't hammer YouTube.
  Future<void> _runYouTube() async {
    if (_ytBusy) return;
    _ytBusy = true;
    try {
      while (_ytQueue.isNotEmpty) {
        final item = _ytQueue.removeAt(0);
        if (!items.contains(item)) continue;
        await _downloadYouTube(item);
      }
    } finally {
      _ytBusy = false;
    }
  }

  Future<void> _downloadYouTube(DownloadItem it) async {
    final folder = library.musicFolder;
    if (folder == null) {
      _fail(it, 'choose a music folder first');
      return;
    }
    final id = it.youtubeId!;
    it
      ..state = DlState.requesting
      ..attempts += 1;
    notifyListeners();
    final incoming = Directory(p.join((await getApplicationSupportDirectory()).path, 'incoming'));
    await incoming.create(recursive: true);
    File? audioFile;
    File? cover;
    try {
      final (info, file) = await youtube.source.fetch(
        id,
        incoming,
        onStatus: (s) {
          it.note = s;
          notifyListeners();
        },
        onInfo: (info) {
          it
            ..note = null
            ..title = '${info.artist} - ${info.title}'
            ..albumFolder = info.artist
            ..size = info.size
            ..received = 0
            ..state = DlState.transferring;
          notifyListeners();
        },
        onProgress: (got, total) {
          it.received = got;
          if (total > 0) it.size = total;
          final now = DateTime.now();
          if (now.difference(_lastNotify) > const Duration(milliseconds: 250)) {
            _lastNotify = now;
            notifyListeners();
          }
        },
      );
      audioFile = file;
      it.state = DlState.converting;
      notifyListeners();
      cover = await youtube.thumbnail(id, File(p.join(incoming.path, 'yt_$id.jpg')));
      final dir = p.join(folder, 'YouTube', _safeName(info.artist));
      var out = p.join(dir, '${_safeName(info.title)}.mp3');
      var n = 2;
      while (await File(out).exists()) {
        out = p.join(dir, '${_safeName(info.title)} ($n).mp3');
        n++;
      }
      final q = library.quality;
      await convertYouTubeAudio(
        input: audioFile.path,
        output: out,
        kbps: q == Quality.original ? 320 : q.kbps,
        info: info,
        cover: cover?.path,
      );
      it
        ..state = DlState.done
        ..output = out;
      notifyListeners();
      _toImport.add(out);
      _importTimer?.cancel();
      _importTimer = Timer(const Duration(seconds: 2), () {
        final batch = List.of(_toImport);
        _toImport.clear();
        library.addFiles(batch);
      });
    } catch (e) {
      it.note = null;
      _fail(it, youTubeErrorText(e));
    } finally {
      // Clear away this video's leftovers (also from a failed try).
      try {
        await for (final f in incoming.list()) {
          if (p.basename(f.path).startsWith('yt_$id.')) await f.delete();
        }
      } catch (_) {}
    }
  }

  void clearFinished() {
    items.removeWhere((i) => i.state == DlState.done);
    notifyListeners();
  }

  void remove(DownloadItem item) {
    items.remove(item);
    notifyListeners();
  }

  Future<void> _request(DownloadItem item) async {
    item
      ..state = DlState.requesting
      ..error = null
      ..attempts += 1;
    notifyListeners();
    try {
      await client.requestDownload(item.user, item.remotePath);
      if (item.state == DlState.requesting) item.state = DlState.queued;
      notifyListeners();
      // Ask where we are in their line shortly after.
      Future.delayed(const Duration(seconds: 5), () {
        if (item.state == DlState.queued) client.askPlaceInQueue(item.user, item.remotePath).ignore();
      });
    } catch (e) {
      _fail(item, "couldn't reach ${item.user}");
    }
  }

  void _fail(DownloadItem item, String why) {
    item
      ..state = DlState.failed
      ..error = why;
    notifyListeners();
  }

  DownloadItem? _find(String user, String path) {
    for (final i in items) {
      if (i.user == user && i.remotePath == path && !i.finished) return i;
    }
    return null;
  }

  @override
  bool onTransferRequest(String user, int token, String path, int size) {
    final item = _find(user, path);
    if (item == null || item.state == DlState.transferring) return false;
    item.token = token;
    if (size > 0) item.size = size;
    notifyListeners();
    return true;
  }

  @override
  Future<void> onFileConnection(String user, int token, ByteConn conn) async {
    DownloadItem? item;
    for (final i in items) {
      if (i.token == token && i.user == user && !i.finished) item = i;
    }
    if (item == null) {
      conn.close();
      return;
    }
    final it = item;
    it
      ..state = DlState.transferring
      ..received = 0;
    notifyListeners();
    final incoming = Directory(p.join((await getApplicationSupportDirectory()).path, 'incoming'));
    await incoming.create(recursive: true);
    final partial = File(p.join(incoming.path, '${token}_${_safeName(it.name)}'));
    final sink = partial.openWrite();
    try {
      conn.send((Msg()..u64(0)).body);
      while (it.received < it.size) {
        final chunk = await conn.readSome(timeout: const Duration(seconds: 90));
        if (chunk == null) break;
        sink.add(chunk);
        it.received += chunk.length;
        final now = DateTime.now();
        if (now.difference(_lastNotify) > const Duration(milliseconds: 250)) {
          _lastNotify = now;
          notifyListeners();
        }
      }
    } catch (_) {
    } finally {
      await sink.close();
      conn.close();
    }
    if (it.received < it.size) {
      try {
        await partial.delete();
      } catch (_) {}
      if (it.attempts < 3) {
        _request(it);
      } else {
        _fail(it, 'transfer kept breaking off');
      }
      return;
    }
    await _finish(it, partial.path);
  }

  Future<void> _finish(DownloadItem it, String partial) async {
    final folder = library.musicFolder;
    if (folder == null) {
      _fail(it, 'choose a music folder first');
      return;
    }
    it.state = DlState.converting;
    notifyListeners();
    final base = p.basenameWithoutExtension(it.name);
    final quality = library.quality;
    final ext = targetExtension(p.extension(it.name).replaceFirst('.', ''), quality);
    var out = p.join(folder, 'Soulseek', _safeName(it.albumFolder), '${_safeName(base)}.$ext');
    var n = 2;
    while (await File(out).exists()) {
      out = p.join(folder, 'Soulseek', _safeName(it.albumFolder), '${_safeName(base)} ($n).$ext');
      n++;
    }
    try {
      await convertForLibrary(partial, out, quality);
      it
        ..state = DlState.done
        ..output = out;
      _toImport.add(out);
      _importTimer?.cancel();
      _importTimer = Timer(const Duration(seconds: 2), () {
        final batch = List.of(_toImport);
        _toImport.clear();
        library.addFiles(batch);
      });
    } catch (e) {
      _fail(it, 'could not convert');
    }
    notifyListeners();
  }

  @override
  void onUploadDenied(String user, String path, String reason) {
    final item = _find(user, path);
    if (item != null) _fail(item, reason.isEmpty ? 'refused by $user' : reason);
  }

  @override
  void onUploadFailed(String user, String path) {
    final item = _find(user, path);
    if (item == null) return;
    if (item.attempts < 3) {
      _request(item);
    } else {
      _fail(item, 'the other side kept failing');
    }
  }

  @override
  void onPlaceInQueue(String user, String path, int place) {
    final item = _find(user, path);
    if (item != null && item.state == DlState.queued) {
      item.place = place;
      notifyListeners();
    }
  }
}
