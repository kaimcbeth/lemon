// yt-dlp: the YouTube downloader used on Mac and Windows.
//
// YouTube changes often, and yt-dlp is the tool that keeps up fastest, so
// Lemon doesn't build it in: the first YouTube download fetches the official
// yt-dlp program from its GitHub releases, plus Deno (which yt-dlp needs to
// solve YouTube's JavaScript checks), into Lemon's own support folder. After
// that yt-dlp updates itself at most once a day.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'youtube.dart';

/// The format yt-dlp picks: AAC audio if there is one, otherwise the best audio.
const kYtDlpAudioFormat = 'bestaudio[ext=m4a]/bestaudio/best';

class YtDlpSource implements YouTubeSource {
  YtDlpSource({this.toolsDir, this.ytDlpPath, this.denoPath, this.stallLimit = const Duration(minutes: 2)});

  /// Where the programs are kept (defaults to Lemon's support folder/tools).
  final String? toolsDir;

  /// Fixed paths, for tests: skips fetching the programs.
  final String? ytDlpPath, denoPath;

  Future<(String, String?)>? _ready;
  final _running = <Process>{};

  /// No output from yt-dlp for this long means it's stuck.
  final Duration stallLimit;

  static String get _exe => Platform.isWindows ? '.exe' : '';

  Future<(String, String?)> _tools(void Function(String)? onStatus) {
    if (ytDlpPath != null) return Future.value((ytDlpPath!, denoPath));
    return _ready ??= _setUp(onStatus).catchError((Object e) {
      _ready = null; // try again next time
      throw e;
    });
  }

  Future<(String, String?)> _setUp(void Function(String)? onStatus) async {
    final dir = Directory(toolsDir ?? p.join((await getApplicationSupportDirectory()).path, 'tools'));
    await dir.create(recursive: true);
    final ytdlp = File(p.join(dir.path, 'yt-dlp$_exe'));
    final deno = File(p.join(dir.path, 'deno$_exe'));
    if (!await ytdlp.exists()) {
      onStatus?.call('Setting up YouTube downloads (one time)…');
      final name = Platform.isWindows ? 'yt-dlp.exe' : 'yt-dlp_macos';
      await _download(Uri.parse('https://github.com/yt-dlp/yt-dlp/releases/latest/download/$name'), ytdlp);
      await _makeRunnable(ytdlp.path);
    } else if (DateTime.now().difference(await ytdlp.lastModified()) > const Duration(days: 1)) {
      // YouTube keeps changing; a fresh yt-dlp keeps up.
      onStatus?.call('Updating the YouTube downloader…');
      try {
        await Process.run(ytdlp.path, ['-U']).timeout(const Duration(seconds: 90));
      } catch (_) {}
      try {
        await ytdlp.setLastModified(DateTime.now());
      } catch (_) {}
    }
    if (!await deno.exists()) {
      onStatus?.call('Setting up YouTube downloads (one time)…');
      try {
        await _fetchDeno(deno);
      } catch (_) {
        // yt-dlp still works for many videos without it.
      }
    }
    return (ytdlp.path, await deno.exists() ? deno.path : null);
  }

  Future<void> _fetchDeno(File to) async {
    String asset;
    if (Platform.isWindows) {
      asset = 'deno-x86_64-pc-windows-msvc.zip';
    } else {
      final arch = (await Process.run('uname', ['-m'])).stdout.toString().trim();
      asset = arch == 'arm64' ? 'deno-aarch64-apple-darwin.zip' : 'deno-x86_64-apple-darwin.zip';
    }
    final zip = File('${to.path}.zip');
    await _download(Uri.parse('https://github.com/denoland/deno/releases/latest/download/$asset'), zip);
    try {
      final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
      final entry = archive.files.firstWhere((f) => f.isFile && p.basename(f.name) == 'deno$_exe');
      final tmp = File('${to.path}.part');
      await tmp.writeAsBytes(entry.content as List<int>, flush: true);
      await tmp.rename(to.path);
      await _makeRunnable(to.path);
    } finally {
      try {
        await zip.delete();
      } catch (_) {}
    }
  }

  static Future<void> _makeRunnable(String path) async {
    if (Platform.isWindows) return;
    await Process.run('chmod', ['755', path]);
    try {
      await Process.run('xattr', ['-d', 'com.apple.quarantine', path]);
    } catch (_) {}
  }

  static Future<void> _download(Uri url, File to) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    final tmp = File('${to.path}.part');
    try {
      final req = await client.getUrl(url);
      final res = await req.close().timeout(const Duration(seconds: 30));
      if (res.statusCode != 200) {
        await res.drain<void>();
        throw YouTubeProblem("couldn't fetch the YouTube downloader (error ${res.statusCode})");
      }
      await res.timeout(const Duration(seconds: 60)).pipe(tmp.openWrite());
      await tmp.rename(to.path);
    } on SocketException {
      throw const YouTubeProblem("couldn't fetch the YouTube downloader: no internet connection");
    } finally {
      client.close(force: true);
    }
  }

  List<String> _common(String? deno) => [
        '--ignore-config',
        '--no-warnings',
        '--no-progress',
        if (deno != null) ...['--js-runtimes', 'deno:$deno'],
      ];

  /// Runs yt-dlp; stdout lines go to [onLine]. Throws a [YouTubeProblem]
  /// with yt-dlp's own reason if it fails, or if it goes quiet for too long.
  Future<void> _run(String exe, List<String> args, void Function(String line) onLine) async {
    final proc = await Process.start(exe, args);
    _running.add(proc);
    final errors = <String>[];
    var stalled = false;
    Timer? watchdog;
    void poke() {
      watchdog?.cancel();
      watchdog = Timer(stallLimit, () {
        stalled = true;
        proc.kill();
      });
    }

    poke();
    final out = proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
      poke();
      onLine(l);
    });
    final err = proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
      poke();
      if (l.trim().isNotEmpty) errors.add(l.trim());
    });
    final code = await proc.exitCode;
    watchdog?.cancel();
    // Read what's left, but don't wait on a helper process that kept the pipe open.
    try {
      await Future.wait([out.asFuture<void>(), err.asFuture<void>()]).timeout(const Duration(seconds: 5));
    } catch (_) {}
    await out.cancel();
    await err.cancel();
    _running.remove(proc);
    if (stalled) throw const YouTubeProblem('YouTube stopped answering; try again');
    if (code != 0) throw YouTubeProblem(ytDlpErrorText(errors));
  }

  @override
  Future<List<String>> playlistVideos(String playlistId) async {
    final (exe, deno) = await _tools(null);
    final ids = <String>[];
    await _run(exe, [
      ..._common(deno),
      '--flat-playlist',
      '--print',
      'id',
      'https://www.youtube.com/playlist?list=$playlistId',
    ], (l) {
      final id = l.trim();
      if (RegExp(r'^[\w-]{11}$').hasMatch(id)) ids.add(id);
    });
    return ids;
  }

  @override
  Future<(YouTubeVideoInfo, File)> fetch(
    String id,
    Directory dir, {
    required void Function(YouTubeVideoInfo info) onInfo,
    required void Function(int received, int total) onProgress,
    void Function(String status)? onStatus,
  }) async {
    final (exe, deno) = await _tools(onStatus);
    final url = 'https://www.youtube.com/watch?v=$id';
    // 1. Look it up (the info is saved so step 2 doesn't ask YouTube again).
    final json = StringBuffer();
    await _run(exe, [..._common(deno), '--no-playlist', '-f', kYtDlpAudioFormat, '-J', url], json.writeln);
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(json.toString()) as Map<String, dynamic>;
    } catch (_) {
      throw const YouTubeProblem("YouTube didn't answer as expected (no video details)");
    }
    final info = ytDlpVideoInfo(id, data);
    onInfo(info);
    final infoFile = File(p.join(dir.path, 'yt_$id.info.json'));
    await infoFile.writeAsString(json.toString());
    // 2. Download just the audio.
    final out = File(p.join(dir.path, 'yt_$id.${info.extension}'));
    try {
      await _run(exe, [
        ..._common(deno).where((a) => a != '--no-progress'),
        '--load-info-json', infoFile.path,
        '-f', kYtDlpAudioFormat,
        '--no-part',
        '--no-mtime',
        '--force-overwrites',
        '--newline',
        '--progress-template', 'download:LEMON %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s',
        '-o', p.join(dir.path, 'yt_$id.%(ext)s'),
      ], (l) {
        final pr = parseYtDlpProgress(l);
        if (pr != null) onProgress(pr.$1, pr.$2 > 0 ? pr.$2 : info.size);
      });
    } finally {
      try {
        await infoFile.delete();
      } catch (_) {}
    }
    if (!await out.exists()) throw const YouTubeProblem("the download didn't arrive");
    return (info, out);
  }

  @override
  void close() {
    for (final proc in _running) {
      proc.kill();
    }
    _running.clear();
  }
}

/// Reads the details yt-dlp gives with -J.
YouTubeVideoInfo ytDlpVideoInfo(String id, Map<String, dynamic> d) {
  String? str(String k) {
    final v = d[k];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  int count(String k) => (d[k] as num?)?.toInt() ?? 0;
  final ext = str('ext') ?? 'm4a';
  final artist = str('artist') ?? (d['artists'] is List && (d['artists'] as List).isNotEmpty ? '${(d['artists'] as List).first}' : null);
  return videoInfo(
    id: id,
    videoTitle: str('title') ?? 'YouTube video $id',
    channel: str('channel') ?? str('uploader') ?? '',
    musicArtist: str('track') != null ? artist : null,
    musicTitle: artist != null ? str('track') : null,
    size: count('filesize') > 0 ? count('filesize') : count('filesize_approx'),
    extension: ext,
  );
}

/// "LEMON 1234 5678 NA" → (1234, 5678). Null for other lines.
(int, int)? parseYtDlpProgress(String line) {
  final m = RegExp(r'LEMON (\S+) (\S+) (\S+)').firstMatch(line);
  if (m == null) return null;
  final got = double.tryParse(m.group(1)!)?.round();
  if (got == null) return null;
  final total = double.tryParse(m.group(2)!)?.round() ?? double.tryParse(m.group(3)!)?.round() ?? 0;
  return (got, total);
}

/// A plain reason from yt-dlp's error output.
String ytDlpErrorText(List<String> stderr) {
  final error = stderr.lastWhere((l) => l.startsWith('ERROR'), orElse: () => stderr.isEmpty ? '' : stderr.last);
  final e = error.toLowerCase();
  if (e.contains('private video')) return 'this video is private';
  if (e.contains('confirm your age') || e.contains('age-restricted')) return "this video has an age limit, so YouTube won't share it";
  if (e.contains('not a bot')) return 'YouTube thinks Lemon is a bot; try again later';
  if (e.contains('video unavailable') || e.contains('has been removed') || e.contains('not available')) {
    return "the video isn't available (removed or blocked here)";
  }
  if (e.contains('members-only') || e.contains('join this channel')) return 'this video is for channel members only';
  if (e.contains('unable to download') && (e.contains('urlopen') || e.contains('getaddrinfo') || e.contains('connection'))) {
    return 'no connection to YouTube';
  }
  if (error.isEmpty) return 'the YouTube downloader stopped without saying why';
  final cleaned = error.replaceFirst(RegExp(r'^ERROR:\s*(\[[^\]]+\]\s*)?([\w-]{11}:\s*)?'), '');
  return cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned;
}
