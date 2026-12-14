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
  runApp(LemonApp(library: library, player: player));
  if (Platform.environment['LEMON_DEMO'] == '1') {
    library.loadDemo(demoTracks());
    player.showDemo(library.tracks, 2);
    return;
  }
  // Pick up anything that changed in the music folder since last time.
  library.scan();
}

class LemonApp extends StatelessWidget {
  const LemonApp({super.key, required this.library, required this.player});

  final LibraryStore library;
  final PlayerController player;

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
      home: HomeScreen(library: library, player: player),
    );
  }
}
