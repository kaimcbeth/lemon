import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/demo.dart';
import 'package:lemon/downloads.dart';
import 'package:lemon/library.dart';
import 'package:lemon/player.dart';
import 'package:lemon/soulseek/client.dart';
import 'package:lemon/soulseek/shares.dart';
import 'package:lemon/ui/artist_page.dart';
import 'package:lemon/ui/home.dart';
import 'package:lemon/ui/widgets.dart';
import 'package:lemon/visualizer.dart';

void main() {
  test('the quick filter keeps songs rated at least the minimum, never unrated ones', () {
    Track song(double? r) => Track(id: 1, path: '/x.mp3', title: 't', artist: 'a', album: 'b', rating: r);
    expect(passesMinRating(song(8), 8), isTrue);
    expect(passesMinRating(song(7.5), 8), isFalse);
    expect(passesMinRating(song(7.5), 7.5), isTrue);
    expect(passesMinRating(song(null), 7.5), isFalse);
  });

  testWidgets('artist and genre pages filter their songs to 7.5+, 8+ or 9+', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1600, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final dir = Directory.systemTemp.createTempSync('lemon-quick-filter');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    lib.loadDemo(demoTracks());
    lib.setSetting('onboarded', '1');
    final client = SoulseekClient(ShareIndex());
    await tester.pumpWidget(MaterialApp(
      home: HomeScreen(
        library: lib,
        player: PlayerController(lib),
        client: client,
        downloads: DownloadManager(client, lib),
        onSharesChanged: () async {},
        analyzer: AudioAnalyzer(),
      ),
    ));
    await tester.pump();

    Future<void> doubleClick(Finder f) async {
      await tester.tap(f);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    List<Track> rows() => tester.widget<TrackTable>(find.byType(TrackTable)).tracks;
    Future<void> pick(String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    // An artist's page starts with every song.
    await doubleClick(find.descendant(of: find.byType(TrackTable), matching: find.text('Juniper Drive')).first);
    final all = lib.tracks.where((t) => t.browseArtist == 'Juniper Drive').toList();
    expect(rows(), hasLength(all.length));

    // The filter sits at the far right of the bar above the songs.
    expect(tester.getRect(find.byKey(const ValueKey('artist-min-rating-9'))).right, greaterThan(1600 - 40));

    // 8+ keeps only the songs rated 8 or higher, and the bar says how many of them there are.
    await pick('artist-min-rating-8');
    final eight = all.where((t) => (t.rating ?? 0) >= 8).toList();
    expect(eight, isNotEmpty);
    expect(eight.length, lessThan(all.length));
    expect(rows().map((t) => t.id).toSet(), eight.map((t) => t.id).toSet());
    expect(tester.widget<Text>(find.byKey(const ValueKey('artist-page-song-count'))).data,
        '${eight.length} of ${all.length} songs');

    // 7.5+ and 9+ work the same way.
    await pick('artist-min-rating-7.5');
    expect(rows().every((t) => t.rating! >= 7.5), isTrue);
    expect(rows().length, all.where((t) => (t.rating ?? 0) >= 7.5).length);
    await pick('artist-min-rating-9');
    expect(rows().every((t) => (t.rating ?? 0) >= 9), isTrue);

    // Clicking the chosen one again goes back to every song; so does All.
    await pick('artist-min-rating-9');
    expect(rows(), hasLength(all.length));
    await pick('artist-min-rating-8');
    await pick('artist-min-rating-all');
    expect(rows(), hasLength(all.length));

    // The filter carries over to the next page, here a genre's.
    await pick('artist-min-rating-8');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await doubleClick(find.descendant(of: find.byType(TrackTable), matching: find.text('Indie')).first);
    expect(find.byType(CollectionPage), findsOneWidget);
    final indie = lib.tracks.where((t) => t.browseGenre == 'Indie').toList();
    expect(rows().map((t) => t.id).toSet(), indie.where((t) => (t.rating ?? 0) >= 8).map((t) => t.id).toSet());
    await pick('genre-min-rating-all');
    expect(rows(), hasLength(indie.length));

    // An album's page has no filter: it always lists the whole album.
    await pick('genre-min-rating-9');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await doubleClick(find.descendant(of: find.byType(TrackTable), matching: find.text('Golden Hour Tapes')).first);
    expect(find.byKey(const ValueKey('album-min-rating-all')), findsNothing);
    expect(rows(), hasLength(lib.tracks.where((t) => t.album == 'Golden Hour Tapes').length));
  });
}
