import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/ui/radio.dart';

Track song(int id, [double? rating]) => Track(id: id, path: '/music/$id.mp3', title: 'Song $id', rating: rating);

void main() {
  test('the radio plays only unrated songs, each once, in a random order', () {
    final songs = [for (var i = 0; i < 30; i++) song(i, i % 3 == 0 ? 7 : null)];
    final order = unratedRadioOrder(songs, Random(4));
    expect(order.every((t) => t.rating == null), isTrue);
    expect(order.map((t) => t.id).toSet(), {for (final t in songs) if (t.rating == null) t.id});
    expect(order.length, 20);
    expect(order.map((t) => t.id), isNot([for (final t in songs) if (t.rating == null) t.id]));
  });

  test('a new round leaves out the song that is on', () {
    final songs = [song(1), song(2), song(3)];
    expect(unratedRadioOrder(songs, Random(1), skip: songs[1]).map((t) => t.id).toSet(), {1, 3});
  });

  test('songs rated before their turn are passed over', () {
    final queue = [song(1), song(2, 6), song(3, 8.5), song(4), song(5)];
    expect(nextUnratedIndex(queue, 0), 3);
    expect(nextUnratedIndex(queue, 3), 4);
    expect(nextUnratedIndex(queue, 4), -1);
  });

  testWidgets('the big buttons rate the song that is on, with a half point', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lemon-radio');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    final player = PlayerController(lib);
    final unrated = lib.tracks.where((t) => t.rating == null).toList();
    expect(unrated, isNotEmpty, reason: 'the demo library needs some unrated songs');
    player.showRadioDemo(unrated, 0);
    final rated = <(int, double?)>[];
    final saved = ValueNotifier(0);

    Widget panel() => MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: Listenable.merge([player, saved]),
              builder: (_, __) => RadioRatingPanel(
                player: player,
                library: lib,
                onRate: (t, v) {
                  rated.add((t.id, v));
                  t.rating = v; // what the library does once the file is written
                  saved.value++;
                },
              ),
            ),
          ),
        );
    await tester.binding.setSurfaceSize(const Size(1200, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(panel());

    expect(find.text('${unrated.length} songs left to rate'), findsOneWidget);
    // No half point until a number is picked.
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('radio-half'))).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('radio-rate-7')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('radio-half')));
    await tester.pump();
    expect(rated, [(unrated.first.id, 7.0), (unrated.first.id, 7.5)]);
    expect(find.text('Rated 7.5'), findsOneWidget);
    expect(find.text('Next'), findsOneWidget); // it says Skip until the song is rated

    // Stop leaves the radio; the song stays on.
    await tester.tap(find.byKey(const ValueKey('radio-stop')));
    await tester.pump();
    expect(player.radio, isFalse);
    expect(player.current, unrated.first);
  });
}
