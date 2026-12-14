import 'dart:io';

import 'package:flutter/material.dart';

import 'demo.dart';

import 'library.dart';
import 'player.dart';
import 'ui/home.dart';

const kLemon = Color(0xFFF5D90A);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final library = LibraryStore();
  await library.open();
  final player = PlayerController(library);
  final demo = Platform.environment['LEMON_DEMO'];
  runApp(LemonApp(library: library, player: player, demo: demo));
  if (demo != null && demo.isNotEmpty && demo != '0') {
    if (demo == 'scanning') {
      library.scanning = true;
      library.scanTotal = 4210;
      library.scanDone = 1830;
      library.musicFolder = '/Users/you/Music/Lemon';
    } else if (demo != 'welcome') {
      library.loadDemo(demoTracks());
      player.showDemo(library.tracks, 2);
    }
    return;
  }
  // Pick up anything that changed in the music folder since last time.
  library.scan();
}

class LemonApp extends StatelessWidget {
  const LemonApp({super.key, required this.library, required this.player, this.demo});

  final LibraryStore library;
  final PlayerController player;
  final String? demo;

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: kLemon, brightness: Brightness.dark);
    return MaterialApp(
      title: 'Lemon',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: scheme,
        useMaterial3: true,
        visualDensity: VisualDensity.compact,
        scaffoldBackgroundColor: const Color(0xFF1C1C1E),
        dividerColor: Colors.white12,
      ),
      home: HomeScreen(library: library, player: player, demo: demo),
    );
  }
}
