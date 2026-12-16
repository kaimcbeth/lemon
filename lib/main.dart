import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import 'artist_photos.dart';
import 'demo.dart';
import 'downloads.dart';
import 'library.dart';
import 'party/party.dart';
import 'player.dart';
import 'soulseek/client.dart';
import 'soulseek/shares.dart';
import 'ui/confetti.dart';
import 'ui/home.dart';
import 'ui/mobile.dart';
import 'updater.dart';
import 'visualizer.dart';

const kLemon = Color(0xFFF5D90A);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // On Windows songs play through media_kit; Mac and Android keep their own players.
  JustAudioMediaKit.ensureInitialized(linux: false, windows: true);
  final library = LibraryStore();
  await library.open();
  final player = PlayerController(library);
  final shares = ShareIndex();
  final client = SoulseekClient(shares)..preferredPort = int.tryParse(library.getSetting('slsk_port') ?? '') ?? 2234;
  final downloads = DownloadManager(client, library);
  final party = LemonParty(library);
  Future<void> rebuildShares() async {
    await shares.rebuild(library.sharedFolders);
    client.announceShares();
  }

  var demo = Platform.environment['LEMON_DEMO'];
  if (Platform.isAndroid) {
    // Screenshot mode on Android is switched on with: adb shell setprop debug.lemon.demo <screen>
    try {
      final r = await Process.run('getprop', ['debug.lemon.demo']);
      final v = (r.stdout as String).trim();
      if (v.isNotEmpty) demo = v;
    } catch (_) {}
  }
  // Screenshot mode never goes online for photos.
  ArtistPhotos.instance.enabled = (demo == null || demo.isEmpty || demo == '0') && library.getSetting('artist_photos') != 'off';
  unawaited(ArtistPhotos.instance.open());
  runApp(LemonApp(
    library: library,
    player: player,
    client: client,
    downloads: downloads,
    party: party,
    onSharesChanged: rebuildShares,
    analyzer: AudioAnalyzer(),
    demo: demo,
  ));
  if (demo != null && demo.isNotEmpty && demo != '0') {
    if (demo == 'scanning') {
      library.scanning = true;
      library.scanTotal = 4210;
      library.scanDone = 1830;
      library.musicFolder = LibraryStore.demoMusicFolder;
    } else if (demo != 'welcome') {
      library.loadDemo(demoTracks());
      player.showDemo(library.tracks, 2);
    }
    if (demo == 'soulseek' || demo == 'downloads') showDemoSoulseek(client, downloads);
    return;
  }
  rebuildShares();
  // Sign back in to Lemon Party, if signed in last time.
  unawaited(party.start());
  final user = library.getSetting('slsk_user');
  final pass = library.getSetting('slsk_pass');
  if (user != null && user.isNotEmpty && pass != null && pass.isNotEmpty) client.connect(user, pass);
  // Pick up anything that changed in the music folder since last time.
  library.scan();
  // Look for a newer Lemon (quietly; only speaks up if there is one).
  WidgetsBinding.instance.addPostFrameCallback((_) => Updater.start());
}

class LemonApp extends StatelessWidget {
  const LemonApp({
    super.key,
    required this.library,
    required this.player,
    required this.client,
    required this.downloads,
    required this.party,
    required this.onSharesChanged,
    required this.analyzer,
    this.demo,
  });
  final AudioAnalyzer analyzer;

  final LibraryStore library;
  final PlayerController player;
  final SoulseekClient client;
  final DownloadManager downloads;
  final LemonParty party;
  final Future<void> Function() onSharesChanged;
  final String? demo;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: kLemon, brightness: Brightness.dark);
    return MaterialApp(
      title: 'Lemon',
      scaffoldMessengerKey: Updater.messengerKey,
      navigatorKey: Updater.navigatorKey,
      debugShowCheckedModeBanner: false,
      builder: (context, child) => Confetti(perfectTens: library.perfectTens, child: child!),
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        visualDensity: VisualDensity.compact,
        scaffoldBackgroundColor: const Color(0xFF1C1C1E),
        dividerColor: Colors.white12,
      ),
      home: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 700
            ? MobileHome(
                library: library,
                player: player,
                client: client,
                downloads: downloads,
                party: party,
                onSharesChanged: onSharesChanged,
                analyzer: analyzer,
                demo: demo,
              )
            : HomeScreen(
                library: library,
                player: player,
                client: client,
                downloads: downloads,
                party: party,
                onSharesChanged: onSharesChanged,
                analyzer: analyzer,
                demo: demo,
              ),
      ),
    );
  }
}
