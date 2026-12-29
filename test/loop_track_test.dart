import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/ui/widgets.dart';

void main() {
  late LibraryStore lib;
  late _FakeAudio audio;
  late PlayerController player;
  late List<Track> songs;

  Future<void> setUpPlayer(WidgetTester tester) async {
    final dir = Directory.systemTemp.createTempSync('lemon-loop');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    songs = lib.tracks.take(3).toList();
    audio = _FakeAudio();
    player = PlayerController(lib, audio: audio);
  }

  testWidgets('with loop on, a song that ends starts again, and Next still moves on', (tester) async {
    await setUpPlayer(tester);
    await player.playList(songs, 0);
    player.toggleLoopTrack();
    audio.finish();
    await tester.pump();
    audio.finish();
    await tester.pump();
    expect(audio.loaded, [songs[0].path, songs[0].path, songs[0].path]);

    player.next();
    await tester.pump();
    expect(player.current, songs[1]);
    audio.finish();
    await tester.pump();
    expect(player.current, songs[1]);

    player.toggleLoopTrack();
    audio.finish();
    await tester.pump();
    expect(player.current, songs[2]);
  });

  testWidgets('the button beside shuffle turns loop on and off, and it is remembered', (tester) async {
    await setUpPlayer(tester);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: player,
          builder: (_, __) => Row(children: [ShuffleButton(player: player), LoopTrackButton(player: player)]),
        ),
      ),
    ));
    expect(player.loopTrack, isFalse);
    await tester.tap(find.byKey(const ValueKey('loop-track')));
    await tester.pump();
    expect(find.byIcon(Icons.repeat_one_on_outlined), findsOneWidget);
    expect(player.shuffle, isFalse);
    expect(PlayerController(lib, audio: _FakeAudio()).loopTrack, isTrue);

    await tester.tap(find.byKey(const ValueKey('loop-track')));
    await tester.pump();
    expect(find.byIcon(Icons.repeat_one), findsOneWidget);
    expect(PlayerController(lib, audio: _FakeAudio()).loopTrack, isFalse);
  });
}

/// Notes which files were loaded, and ends the song when told to.
class _FakeAudio implements AudioPlayer {
  final loaded = <String>[];
  final _states = StreamController<PlayerState>.broadcast(sync: true);

  void finish() => _states.add(PlayerState(true, ProcessingState.completed));

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;

  @override
  Future<Duration?> setFilePath(String filePath,
      {Duration? initialPosition, bool preload = true, dynamic tag}) async {
    loaded.add(filePath);
    return null;
  }

  @override
  Future<void> play() async {}

  @override
  Future<void> stop() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
