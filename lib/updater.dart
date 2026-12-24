import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:auto_updater/auto_updater.dart';
import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'ui/skin.dart';

/// In-app updates.
///
/// Mac: Sparkle (through the auto_updater package) reads
/// https://lemonmusic.app/appcast.xml, checks each update's EdDSA signature,
/// downloads it, removes the macOS download flag ("quarantine") and swaps the
/// app in place, so an update never hits the Gatekeeper launch hang that a
/// browser download can. Sparkle also checks by itself every hour.
///
/// Android: Lemon reads https://lemonmusic.app/update/android.json, downloads the
/// newer APK and hands it to Android's installer.
///
/// Windows: Lemon reads https://lemonmusic.app/update/windows.json, downloads the
/// newer installer, runs it quietly and closes; the installer swaps Lemon in
/// place and opens it again.
class Updater {
  Updater._();

  static const appcastUrl = 'https://lemonmusic.app/appcast.xml';
  static const androidFeedUrl = 'https://lemonmusic.app/update/android.json';
  static const windowsFeedUrl = 'https://lemonmusic.app/update/windows.json';

  static final messengerKey = GlobalKey<ScaffoldMessengerState>();
  static final navigatorKey = GlobalKey<NavigatorState>();

  static bool get supported => Platform.isMacOS || Platform.isAndroid || Platform.isWindows;

  static bool _started = false;
  static _MacListener? _mac;

  /// Called once after the first frame. Quiet unless an update is found.
  static Future<void> start() async {
    if (_started || !supported) return;
    _started = true;
    try {
      if (Platform.isMacOS) {
        // The feed address is also in Info.plist (SUFeedURL). Set it once only:
        // each setFeedURL restarts Sparkle's updater.
        _mac = _MacListener();
        autoUpdater.addListener(_mac!);
        await autoUpdater.setFeedURL(appcastUrl);
        await autoUpdater.setScheduledCheckInterval(3600);
        await autoUpdater.checkForUpdates(inBackground: true);
      } else if (Platform.isAndroid || Platform.isWindows) {
        await Future<void>.delayed(const Duration(seconds: 5));
        await _checkFeed(quiet: true);
      }
    } catch (e) {
      debugPrint('Update check failed: $e');
    }
  }

  /// "Check for Updates" in Settings: always says what it found.
  static Future<void> checkNow() async {
    try {
      if (Platform.isMacOS) {
        if (!_started) await start();
        final waiting = _mac?.readyOnQuit;
        if (waiting != null) {
          _toast('Lemon $waiting has downloaded. Quit Lemon (⌘Q) and open it again to finish updating.');
          return;
        }
        _toast('Checking for updates…');
        _mac?.waitForAnswer();
        await autoUpdater.checkForUpdates(inBackground: false); // Sparkle shows its own window.
      } else if (Platform.isAndroid || Platform.isWindows) {
        await _checkFeed(quiet: false);
      }
    } catch (e) {
      _toast('Couldn’t check for updates: $e');
    }
  }

  /// "0.8 (build 123)"
  static Future<String> currentVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return '${info.version} (build ${info.buildNumber})';
    } catch (_) {
      return '';
    }
  }

  static Future<void> _checkFeed({required bool quiet}) async {
    final info = await PackageInfo.fromPlatform();
    final current = int.tryParse(info.buildNumber) ?? 0;
    final feed = await _getJson(Platform.isWindows ? windowsFeedUrl : androidFeedUrl);
    final update = AndroidUpdate.fromJson(feed);
    if (update == null || !update.isNewerThan(current)) {
      if (!quiet) _toast('Lemon is up to date (${info.version}, build $current).');
      return;
    }
    final ctx = navigatorKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final go = await showDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        title: Text('Lemon ${update.version} is available'),
        content: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text('You have ${info.version} (build $current).', style: TextStyle(color: Skin.white54)),
            if (update.notes.isNotEmpty) const SizedBox(height: 12),
            for (final n in update.notes)
              Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('•  $n')),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Update')),
        ],
      ),
    );
    if (go != true) return;
    _toast('Downloading Lemon ${update.version}…');
    final dir = await getTemporaryDirectory();
    if (Platform.isWindows) {
      final file = File(p.join(dir.path, 'Lemon-setup-${update.build}.exe'));
      await _download(update.url, file);
      // The installer waits for Lemon to close, replaces it and opens the new one.
      await Process.start(file.path, ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART'], mode: ProcessStartMode.detached);
      exit(0);
    }
    final file = File(p.join(dir.path, 'Lemon-${update.build}.apk'));
    await _download(update.url, file);
    final r = await OpenFilex.open(file.path, type: 'application/vnd.android.package-archive');
    if (r.type != ResultType.done) _toast('Couldn’t open the installer: ${r.message}');
  }

  static Future<Map<String, dynamic>> _getJson(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      return jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    } finally {
      client.close();
    }
  }

  static Future<void> _download(String url, File to) async {
    final client = HttpClient();
    try {
      final res = await (await client.getUrl(Uri.parse(url))).close();
      if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
      final tmp = File('${to.path}.part');
      await res.pipe(tmp.openWrite());
      await tmp.rename(to.path);
    } finally {
      client.close();
    }
  }

  static void _toast(String msg) =>
      messengerKey.currentState?.showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 5)));
}

/// Turns Sparkle's events into a message in Lemon, so Check for Updates never
/// looks like it did nothing.
class _MacListener implements UpdaterListener {
  Timer? _timer;

  /// Set when Sparkle has an update downloaded that installs when Lemon quits
  /// (older builds allowed silent automatic updates). Sparkle shows nothing more
  /// until then, so Lemon says it.
  String? readyOnQuit;

  void waitForAnswer() {
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 10), () {
      Updater._toast('The updater didn’t answer. If an update already downloaded, it installs when you quit Lemon, '
          'so quit and reopen Lemon to finish it.');
    });
  }

  void _answered() {
    _timer?.cancel();
    _timer = null;
  }

  @override
  void onUpdaterError(UpdaterError? error) {
    final wasWaiting = _timer != null;
    _answered();
    if (wasWaiting) Updater._toast('Couldn’t check for updates: ${error?.message ?? 'unknown error'}');
  }

  @override
  void onUpdaterCheckingForUpdate(Appcast? appcast) {}

  @override
  void onUpdaterUpdateAvailable(AppcastItem? appcastItem) => _answered();

  @override
  void onUpdaterUpdateNotAvailable(UpdaterError? error) => _answered(); // Sparkle says "You're up to date".

  @override
  void onUpdaterUpdateDownloaded(AppcastItem? appcastItem) => _answered();

  @override
  void onUpdaterBeforeQuitForUpdate(AppcastItem? appcastItem) {
    // auto_updater forwards Sparkle's willInstallUpdateOnQuit here.
    _answered();
    readyOnQuit = appcastItem?.displayVersionString ?? appcastItem?.versionString ?? 'A new version';
    Updater._toast('Lemon $readyOnQuit is ready. Quit Lemon (⌘Q) and open it again to finish updating.');
  }
}

/// The Android and Windows feeds: {"version": "0.8", "build": 123, "url": "...apk or .exe", "notes": ["..."]}
class AndroidUpdate {
  AndroidUpdate({required this.version, required this.build, required this.url, required this.notes});
  final String version;
  final int build;
  final String url;
  final List<String> notes;

  static AndroidUpdate? fromJson(Map<String, dynamic> j) {
    final build = j['build'];
    final url = j['url'];
    if (build is! int || url is! String || url.isEmpty) return null;
    return AndroidUpdate(
      version: '${j['version'] ?? ''}',
      build: build,
      url: url,
      notes: [for (final n in (j['notes'] as List? ?? const [])) '$n'],
    );
  }

  bool isNewerThan(int currentBuild) => build > currentBuild;
}
