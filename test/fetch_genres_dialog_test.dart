import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lemon/genres.dart';
import 'package:lemon/library.dart';
import 'package:lemon/ui/fetch_genres_dialog.dart';

/// Answers straight away instead of asking the real services.
class _FakeFetcher extends GenreFetcher {
  _FakeFetcher() : super(lastFmKey: 'key');

  @override
  Future<void> fetch(AlbumGenre a) async {
    if (a.album == 'Node') {
      a
        ..options = ['Metalcore', 'Progressive Metal']
        ..genre = 'Metalcore'
        ..source = 'MusicBrainz';
    } else if (a.album == 'Mesmer') {
      a
        ..options = ['Metalcore']
        ..genre = 'Metalcore'
        ..source = 'Last.fm';
    } else {
      a.problem = 'No genre found';
    }
    a.done = true;
  }
}

void main() {
  testWidgets('lists one genre per album, ticks the ones that change, and counts every song on them', (tester) async {
    final dir = Directory.systemTemp.createTempSync('lemon-genres');
    addTearDown(() => dir.deleteSync(recursive: true));
    tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => dir.path);
    final lib = LibraryStore();
    await tester.runAsync(lib.open);
    Track t(int id, String album, String genre) =>
        Track(id: id, path: '/$id.mp3', title: 'T$id', artist: 'Northlane', album: album, genre: genre);
    lib.loadDemo([
      t(1, 'Node', ''),
      t(2, 'Node', 'Metal'),
      t(3, 'Node', ''),
      t(4, 'Mesmer', 'Metalcore'),
      t(5, 'Mesmer', 'Metalcore'),
      t(6, 'Obscura', ''),
    ]);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: FetchGenresDialog(
          library: lib,
          // One song of Node is enough: the whole album is looked up.
          tracks: [lib.tracks[0], lib.tracks[3], lib.tracks[5]],
          fetcher: _FakeFetcher(),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Fetch Genres for 3 Albums'), findsOneWidget);
    expect(find.textContaining('MusicBrainz'), findsWidgets);
    expect(find.textContaining('already set'), findsOneWidget); // Mesmer is Metalcore already.
    expect(find.text('No genre found'), findsOneWidget); // Obscura.
    // Only Node changes, and all three of its songs do.
    expect(find.text('Apply to 3 Songs'), findsOneWidget);
    expect(find.textContaining('Discogs token'), findsOneWidget, reason: 'says a Discogs token would help');
  });
}
